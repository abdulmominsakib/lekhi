//
//  KeyboardViewController.swift
//  LekhiKeyboard
//
//  The custom-keyboard entry point. Subclass of UIInputViewController
//  that hosts the SwiftUI keyboard tree and routes user actions to
//  the riti-backed transliteration engine.
//

import UIKit
import SwiftUI

/// Loads the transliteration engine off the main thread.
///
/// riti parses a 150 000-word dictionary when its context is created. Doing
/// that inline in `viewDidLoad` stalled the keyboard's first appearance,
/// which on slower devices is long enough to look like a hang. The keyboard
/// now presents immediately and the first key press waits — by then loading
/// has almost always already finished.
private final class EngineLoader {

    /// Shared by every loader, so an outgoing engine is freed before its
    /// replacement loads. Two dictionaries in memory at once is a risk under a
    /// keyboard extension's memory limit.
    private static let queue = DispatchQueue(label: "com.lekhi.ios.engine", qos: .userInitiated)

    private let group = DispatchGroup()
    private let lock = NSLock()
    private var loaded: LekhiEngine?
    private var isFinished = false
    private var isCancelled = false

    init(layout: Layout, mode: TypingMode) {
        group.enter()
        Self.queue.async { [self] in
            defer { group.leave() }
            lock.lock()
            let isCancelled = isCancelled
            lock.unlock()
            // Swiped past this layout before its turn came.
            guard !isCancelled else { return }
            let built = LekhiEngineFactory.make(layout: layout, mode: mode)
            lock.lock()
            loaded = built
            isFinished = true
            lock.unlock()
        }
    }

    /// Blocks until loading finishes. Safe to call from several places; a
    /// `DispatchGroup` returns straight away once it is empty.
    func engine() -> LekhiEngine? {
        group.wait()
        lock.lock()
        defer { lock.unlock() }
        return loaded
    }

    /// Non-blocking peek, for lifecycle paths that must never stall.
    func engineIfLoaded() -> LekhiEngine? {
        lock.lock()
        defer { lock.unlock() }
        return isFinished ? loaded : nil
    }

    /// Frees the engine without making the caller wait for one still loading:
    /// this runs on the main thread, in the middle of a language swipe.
    func teardown() {
        lock.lock()
        isCancelled = true
        lock.unlock()
        Self.queue.async { [self] in
            lock.lock()
            let engine = loaded
            loaded = nil
            lock.unlock()
            engine?.teardown()
        }
    }
}

final class KeyboardViewController: UIInputViewController {

    // MARK: - Darwin notification helper
    //
    // We must NOT store a raw unretained pointer to `self` in the
    // CF notification center — if the VC is ever deallocated the
    // pointer becomes dangling and the next notification causes an
    // EXC_BAD_ACCESS (SIGSEGV at 0x20) crash.
    //
    // Instead we:
    //  • wrap `self` in a WeakBox (weak reference, no retain cycle)
    //  • passRetained the box so the C callback always has a live object
    //  • store the raw ptr so we can release it in deinit

    private final class WeakBox {
        weak var controller: KeyboardViewController?
        init(_ c: KeyboardViewController) { controller = c }
    }

    private var darwinObserverPtr: UnsafeMutableRawPointer?

    // MARK: - State

    private let session = InputSession()
    private var engineLoader: EngineLoader?
    private var router: KeyRouter!

    private var hostingController: UIHostingController<KeyboardRootView>?
    private var heightConstraint: NSLayoutConstraint?

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        // Kick the engine off in the background, then build the UI. Fail soft —
        // the keyboard still types plain Latin if the engine never initialises,
        // and the reason is recorded for the host app's diagnostics screen.
        rebuildEngine()

        router = KeyRouter(session: session) { [weak self] in
            self?.engineLoader?.engine()
        }

        // Listen for settings changes from the host app, and for light/dark
        // flips so `.systemAuto` repaints its plate.
        observeSettingsChanges()
        observeAppearanceChanges()

        syncFullAccess()

        // Let the input view take its height from our own constraint rather
        // than the system default.
        inputView?.allowsSelfSizing = true

        installKeyboardView()
        updateBackgroundTheme()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncFullAccess()
        syncPreferences()
        syncHostKeyboardType()
        syncVoiceAvailability()
        let newLayout = LayoutStore.current()
        let newMode = TypingModeStore.current()
        updateBackgroundTheme()
        updateKeyboardHeightConstraint()
        if session.layout != newLayout || session.mode != newMode {
            commitActiveComposition()
            session.layout = newLayout
            session.mode = newMode
            rebuildEngine()
            installKeyboardView()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateBackgroundTheme()
        updateKeyboardHeightConstraint()
        stopSystemGesturesDelayingTouches()
    }

    /// The window a keyboard extension lives in carries the system's
    /// screen-edge gesture recognizers, and they hold back `touchesBegan` near
    /// the edges while they decide whether a system gesture is starting. That
    /// is why the outer columns (q, a, shift, p, l, backspace) and the bottom
    /// row lagged and dropped taps during fast typing while the middle keys
    /// were fine. The keyboard has no use for that delay.
    private func stopSystemGesturesDelayingTouches() {
        var current: UIView? = view
        while let v = current {
            v.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
            current = v.superview
        }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Nowhere to put the words once the keyboard is gone, and the
        // microphone must never outlive it.
        cancelVoiceTyping()
        pendingReconcile?.cancel()
        pendingReconcile = nil
        commitActiveComposition()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateGlobeKeyVisibility()
        updateKeyboardHeightConstraint()
    }

    override func updateViewConstraints() {
        super.updateViewConstraints()
        updateKeyboardHeightConstraint()
    }

    /// Publish whether iOS granted Full Access so the host app can explain it.
    ///
    /// A custom keyboard needs Full Access to drive the Taptic Engine; typing,
    /// suggestions and the settings shared through the App Group work either
    /// way.
    ///
    /// Only reported, never acted on: the feedback calls still go out either
    /// way. Suppressing them here would silence working haptics on any OS
    /// version that turns out not to gate them.
    private func syncFullAccess() {
        FullAccessReporter.record(hasFullAccess)
    }

    /// Mirror the shared preferences onto the session once, instead of having
    /// every keycap read `UserDefaults` while it renders.
    private func syncPreferences() {
        session.theme = ThemeStore.current()
        session.heightOption = KeyboardHeightStore.current()
        session.showCharacterPreview = CharacterPreviewStore.current()
        session.spacebarSwipeEnabled = SpacebarSwipeStore.current()
        session.showKeyHints = KeyHintStore.current()
        session.bengaliDigits = BengaliDigitStore.current()
        session.pinnedKeywords = PinnedKeywordsStore.current()
        session.canSwitchLayouts = LayoutStore.enabled().count > 1
        updateGlobeKeyVisibility()
    }

    /// iOS tells us whether this keyboard has to draw its own globe. Showing
    /// one unconditionally duplicated the system switcher on iOS versions
    /// that provide their own, and showed a dead key when Lekhi is the only
    /// third-party keyboard installed.
    private func updateGlobeKeyVisibility() {
        if session.showsGlobeKey != needsInputModeSwitchKey {
            session.showsGlobeKey = needsInputModeSwitchKey
        }
    }

    private func updateKeyboardHeightConstraint() {
        guard view.frame.width > 0 else { return }
        let safeBottom = view.safeAreaInsets.bottom
        let targetHeight: CGFloat
        if session.isEmojiMode {
            // Apple emoji keyboard is taller than bare letter keys: search +
            // four emoji rows + category strip.
            targetHeight = session.heightOption.emojiPanelHeight(safeAreaBottom: safeBottom)
        } else {
            let showsBar = !session.isEmojiSearchActive
                && !session.hostKeyboardContext.isDigitPad
                && session.mode.showsSuggestionBar
            var height = session.heightOption.totalHeight(
                showsSuggestionBar: showsBar,
                safeAreaBottom: safeBottom
            )
            // Search chrome replaces the suggestion bar and needs room for results.
            if session.isEmojiSearchActive {
                let searchChrome = 44 + (96 * session.heightOption.scaleFactor) + 12
                height += searchChrome
            }
            targetHeight = height
        }
        if let heightConstraint {
            if abs(heightConstraint.constant - targetHeight) > 0.5 {
                heightConstraint.constant = targetHeight
            }
        } else {
            let constraint = view.heightAnchor.constraint(equalToConstant: targetHeight)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            self.heightConstraint = constraint
        }
    }

    /// Adapt layout to the host field's keyboard type (numpad, email, etc.).
    private func syncHostKeyboardType() {
        let context: HostKeyboardContext = {
            switch textDocumentProxy.keyboardType {
            case .numberPad, .asciiCapableNumberPad:
                return .numberPad
            case .phonePad:
                return .phonePad
            case .decimalPad:
                return .decimalPad
            case .numbersAndPunctuation:
                return .numbersAndPunctuation
            case .emailAddress:
                return .email
            default:
                return .standard
            }
        }()

        let previous = session.hostKeyboardContext
        guard previous != context else {
            // Stay locked on the pad / numbers page if the user somehow left it.
            if context.isDigitPad, !session.isEmojiMode {
                // Digit pads ignore layoutMode; nothing to force.
            } else if context == .numbersAndPunctuation,
                      session.layoutMode == .letters,
                      !session.isEmojiMode {
                session.layoutMode = .numbers
            }
            return
        }

        session.hostKeyboardContext = context
        session.isEmojiMode = false
        session.clearEmojiSearch()

        switch context {
        case .numberPad, .phonePad, .decimalPad:
            session.layoutMode = .numbers
            if session.hasActiveSession {
                commitActiveComposition()
            }
        case .numbersAndPunctuation:
            session.layoutMode = .numbers
            if session.hasActiveSession {
                commitActiveComposition()
            }
        case .email, .standard:
            if previous.isDigitPad || previous == .numbersAndPunctuation {
                session.layoutMode = .letters
            }
        }

        updateKeyboardHeightConstraint()
    }

    private func observeAppearanceChanges() {
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBackgroundTheme()
        }
    }

    private func updateBackgroundTheme() {
        let style: UIUserInterfaceStyle = {
            switch session.theme {
            case .amoledBlack, .darkMechanical: return .dark
            case .classicLight, .retroBeige:    return .light
            case .systemAuto:                   return .unspecified
            }
        }()
        // Runs from `textDidChange`, i.e. after every keystroke. Only touch the
        // overrides when they actually change, so an unchanged theme does not
        // push a trait update through the whole SwiftUI tree each time.
        if overrideUserInterfaceStyle != style {
            overrideUserInterfaceStyle = style
        }
        if let hostingController, hostingController.overrideUserInterfaceStyle != style {
            hostingController.overrideUserInterfaceStyle = style
        }

        let isDark: Bool = {
            if overrideUserInterfaceStyle == .dark { return true }
            if overrideUserInterfaceStyle == .light { return false }
            if isViewLoaded, let tc = viewIfLoaded?.traitCollection {
                return tc.userInterfaceStyle == .dark
            }
            return UITraitCollection.current.userInterfaceStyle == .dark
        }()
        let resolved = session.theme.resolvedPalette(for: isDark ? .dark : .light)
        // On iOS 26 the keyboard sits inside a system container with rounded
        // top corners, and the plate is drawn by SwiftUI in that same shape.
        // Painting the UIKit views too would put square corners back behind
        // it; earlier systems have a square, full-bleed keyboard, so there the
        // UIKit colour just covers the frame before SwiftUI's first pass.
        let bg: UIColor = Theme.usesRoundedContainer ? .clear : resolved.uiBackgroundPlate

        if viewIfLoaded?.backgroundColor != bg { viewIfLoaded?.backgroundColor = bg }
        if inputView?.backgroundColor != bg { inputView?.backgroundColor = bg }
        if hostingController?.view.backgroundColor != .clear {
            hostingController?.view.backgroundColor = .clear
        }

        let usesContainer = Theme.usesRoundedContainer && themeMatchesSystemContainer()
        if session.plateUsesSystemContainer != usesContainer {
            session.plateUsesSystemContainer = usesContainer
        }
    }

    /// Whether the system keyboard container will be the same light/dark as
    /// the active theme. The container follows the host text field — its
    /// `keyboardAppearance`, or else the host app's appearance — not this
    /// controller's override, so a forced-light theme in a dark app would put
    /// light keys on a dark container. Those themes keep their own plate.
    private func themeMatchesSystemContainer() -> Bool {
        let containerIsDark: Bool = {
            switch textDocumentProxy.keyboardAppearance {
            case .dark: return true
            case .light: return false
            default:
                let style = view.window?.traitCollection.userInterfaceStyle
                    ?? UITraitCollection.current.userInterfaceStyle
                return style == .dark
            }
        }()
        switch session.theme {
        case .systemAuto:     return true
        case .classicLight:   return !containerIsDark
        case .darkMechanical: return containerIsDark
        case .amoledBlack, .retroBeige: return false
        }
    }

    // MARK: - Engine

    private func rebuildEngine() {
        engineLoader?.teardown()
        engineLoader = EngineLoader(layout: session.layout, mode: session.mode)
    }

    private func observeSettingsChanges() {
        guard darwinObserverPtr == nil else { return }   // guard against double-registration

        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let box = WeakBox(self)
        // passRetained keeps the box alive for the full lifetime of the registration.
        // takeUnretainedValue() inside the C callback is therefore always safe.
        let ptr = Unmanaged.passRetained(box).toOpaque()
        darwinObserverPtr = ptr

        CFNotificationCenterAddObserver(
            center,
            ptr,
            { _, observerPtr, _, _, _ in
                guard let observerPtr else { return }
                // Safe: the +1 from passRetained keeps the box alive.
                let box = Unmanaged<WeakBox>
                    .fromOpaque(observerPtr)
                    .takeUnretainedValue()
                DispatchQueue.main.async { [weak box] in
                    box?.controller?.handleSettingsChanged()
                }
            },
            DarwinNotification.settingsChanged,
            nil,
            .deliverImmediately
        )
    }

    deinit {
        // Remove the Darwin observer and balance the passRetained from
        // observeSettingsChanges().  Without this the raw pointer lives
        // forever and the next notification delivery crashes on freed memory.
        if let ptr = darwinObserverPtr {
            CFNotificationCenterRemoveObserver(
                CFNotificationCenterGetDarwinNotifyCenter(),
                ptr,
                CFNotificationName(DarwinNotification.settingsChanged),
                nil
            )
            Unmanaged<WeakBox>.fromOpaque(ptr).release()   // balance passRetained
            darwinObserverPtr = nil
        }
        engineLoader?.teardown()
    }

    private func handleSettingsChanged() {
        let newLayout = LayoutStore.current()
        let newMode = TypingModeStore.current()
        let newTheme = ThemeStore.current()
        let newHeight = KeyboardHeightStore.current()

        var needsReinstall = false

        if session.theme != newTheme {
            session.theme = newTheme
            updateBackgroundTheme()
        }

        if session.heightOption != newHeight {
            session.heightOption = newHeight
            updateKeyboardHeightConstraint()
            needsReinstall = true
        }

        session.showCharacterPreview = CharacterPreviewStore.current()
        session.spacebarSwipeEnabled = SpacebarSwipeStore.current()
        session.showKeyHints = KeyHintStore.current()
        session.bengaliDigits = BengaliDigitStore.current()
        session.pinnedKeywords = PinnedKeywordsStore.current()
        session.canSwitchLayouts = LayoutStore.enabled().count > 1
        syncVoiceAvailability()

        if newLayout != session.layout || newMode != session.mode {
            commitActiveComposition()
            session.layout = newLayout
            session.mode = newMode
            rebuildEngine()
            updateKeyboardHeightConstraint()
            needsReinstall = true
        }

        if needsReinstall {
            installKeyboardView()
        }
    }

    // MARK: - SwiftUI hosting

    private func installKeyboardView() {
        hostingController?.willMove(toParent: nil)
        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()

        let root = KeyboardRootView(
            session: session,
            onAction: { [weak self] action in
                self?.dispatch(action: action)
            },
            onCommitCandidate: { [weak self] index in
                self?.commitCandidate(at: index)
            },
            onLongPressCandidate: { [weak self] index in
                self?.saveCandidateAsFavourite(at: index)
            },
            onSwipeLanguage: { [weak self] forward in
                self?.handleSwipeLanguage(forward: forward)
            },
            onVoice: { [weak self] command in
                self?.handleVoice(command)
            }
        )

        let host = UIHostingController(rootView: root)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []

        addChild(host)
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        hostingController = host
        updateBackgroundTheme()
    }

    private func handleSwipeLanguage(forward: Bool) {
        retractSpacebarSpace()
        guard LayoutStore.neighbour(of: session.layout, forward: forward) != session.layout else { return }
        commitActiveComposition()
        session.cycleLanguage(forward: forward)
        rebuildEngine()
    }

    /// Take back the space the spacebar emitted on touch-down, now that the
    /// press has turned out to be a language swipe.
    ///
    /// Decided from the keyboard's own record rather than by looking for a
    /// trailing space in `documentContextBeforeInput`: the proxy has not
    /// necessarily caught up with an insert this recent, so reading it would
    /// leave the stray space behind on exactly the slower hosts where the
    /// swipe is most awkward already.
    private func retractSpacebarSpace() {
        guard spacebarSpaceIsRetractable else { return }
        spacebarSpaceIsRetractable = false
        noteSelfEdit()
        isDispatching = true
        defer { isDispatching = false }
        textDocumentProxy.deleteBackward()
    }

    private var isDispatching = false

    /// What the word being composed has already put in the document, so a
    /// change callback that arrives late — after the next keystroke has moved
    /// the composition on — is recognised as ours instead of being mistaken
    /// for the host rewriting the text. See `ComposingHistory`.
    private var composingHistory = ComposingHistory()

    /// True while the space emitted by the current spacebar touch-down can
    /// still be taken back, i.e. until anything else touches the document.
    private var spacebarSpaceIsRetractable = false

    /// Bumped by every edit the keyboard makes, so a second look that was
    /// scheduled earlier can tell that typing carried on without it.
    private var selfEditGeneration = 0
    private var lastSelfEditAt: Date = .distantPast
    private var pendingReconcile: DispatchWorkItem?

    /// How long the host is given to catch up before a context that still
    /// disagrees is believed.
    private static let reconcileSettleDelay: TimeInterval = 0.15

    /// How long the keyboard must have been idle before a keystroke is allowed
    /// to resolve a pending second look on the spot rather than cancel it.
    private static let reconcileIdleThreshold: TimeInterval = 0.4

    /// Record that the keyboard itself just changed the document, and drop any
    /// second look that was waiting: it was asked about a document this edit
    /// has already moved past.
    private func noteSelfEdit() {
        selfEditGeneration &+= 1
        lastSelfEditAt = Date()
        pendingReconcile?.cancel()
        pendingReconcile = nil
    }

    /// What the word being composed has put in front of the cursor. English
    /// types its letters straight into the document, so that is the buffer.
    private var displayedComposition: String {
        session.layout == .english ? session.buffer : session.committedBengali
    }

    /// The host can clear or rewrite the field without ever calling back —
    /// some messaging apps empty it on send and say nothing. After a pause the
    /// proxy has caught up with the keyboard's own edits, so check the word is
    /// still there before the next key builds on it.
    private func settleIfIdle() {
        guard session.hasActiveSession,
              Date().timeIntervalSince(lastSelfEditAt) > Self.reconcileIdleThreshold else { return }
        resolveReconcileNow()
    }

    /// Clear the composition, and with it the record of what it displayed.
    private func resetComposing() {
        session.resetComposing()
        composingHistory.reset()
    }

    // MARK: - Action dispatch

    private func dispatch(action: KeyAction) {
        // The keyboard has been idle, so the context has settled: whatever it
        // reports now is the document, not our edits in flight. Make sure the
        // word is still there before this keystroke computes a deletion
        // against it — the cursor may have moved, or the host may have cleared
        // the field (a sent message) without telling us.
        settleIfIdle()
        noteSelfEdit()

        isDispatching = true
        defer { isDispatching = false }

        // No `unmarkText()` here: the direct-commit model never creates marked
        // text, and the call was one more round trip to the host per keystroke.

        let outcome = router.route(session.resolvingCase(of: action))

        switch outcome {
        case .replaceComposing(let deleteCount, let insert):
            // The keyboard's own record of what it inserted is the source of
            // truth here. `documentContextBeforeInput` is not usable for a
            // cross-check at this point: the proxy lags our own edits by a
            // frame, so it would report a stale prefix and we would skip the
            // delete, leaving the previous transliteration behind.
            // `reconcileExternalChange` handles genuine divergence instead,
            // where the context has settled.
            for _ in 0..<max(0, deleteCount) {
                textDocumentProxy.deleteBackward()
            }
            if !insert.isEmpty {
                textDocumentProxy.insertText(insert)
            }
        case .insert(let text):
            textDocumentProxy.insertText(text)
        case .deleteBackward:
            textDocumentProxy.deleteBackward()
        case .advanceInputMode:
            advanceToNextInputMode()
        case .none:
            break
        }

        // The spacebar emits on touch-down, before the keyboard can know
        // whether the finger is going to travel on into a language swipe, so
        // that space stays retractable until anything else edits the document.
        spacebarSpaceIsRetractable = (action == .space && outcome == .insert(" "))

        composingHistory.record(displayedComposition)

        if case .emoji = action {
            // The candidate bar disappears in emoji mode, so the input view
            // needs to shrink with it.
            updateKeyboardHeightConstraint()
        }
    }

    private func commitCandidate(at index: Int) {
        // A suggestion left over from a word the host has since cleared must
        // not swap that word back in.
        settleIfIdle()
        noteSelfEdit()

        // Anything else reaching the document ends the window in which the
        // spacebar's touch-down space can still be taken back.
        spacebarSpaceIsRetractable = false

        // Idle bar shows the favourites for the active layout — tap inserts
        // them directly.
        if session.isShowingPinnedKeywords {
            let idle = session.idleCandidates
            guard index >= 0, index < idle.count else { return }
            let chosen = idle[index]
            guard !chosen.isEmpty else { return }
            textDocumentProxy.insertText(chosen)
            HapticManager.shared.candidateSelected()
            return
        }

        switch session.barChoice(at: index) {
        case .savedWord(let phrase):
            commitSavedWord(phrase)
        case .engineCandidate(let engineIndex):
            commitEngineCandidate(at: engineIndex)
        case nil:
            return
        }
    }

    /// Tapping a saved-keyword completion swaps the word being composed for
    /// the full phrase. The engine session is closed without teaching riti a
    /// candidate — the user picked their own phrase, not one of its readings.
    private func commitSavedWord(_ phrase: String) {
        guard !phrase.isEmpty else { return }

        isDispatching = true
        defer { isDispatching = false }

        engineLoader?.engineIfLoaded()?.finishSession()
        let old = session.layout == .english ? session.buffer : session.committedBengali
        resetComposing()

        if phrase != old {
            for _ in 0..<DocumentEdit.deletionSteps(for: old) {
                textDocumentProxy.deleteBackward()
            }
            textDocumentProxy.insertText(phrase)
        }
        HapticManager.shared.candidateSelected()
    }

    private func commitEngineCandidate(at index: Int) {
        guard session.hasActiveSession else { return }
        guard index >= 0, index < session.candidates.count else { return }

        isDispatching = true
        defer { isDispatching = false }

        let chosen = session.candidates[index]

        if session.layout == .english {
            for _ in 0..<DocumentEdit.deletionSteps(for: session.buffer) {
                textDocumentProxy.deleteBackward()
            }
            textDocumentProxy.insertText(chosen + " ")
            resetComposing()
            HapticManager.shared.candidateSelected()
            return
        }

        guard let engine = engineLoader?.engineIfLoaded() else { return }
        _ = engine.commitCandidate(at: index)
        engine.finishSession()
        // The live composing chunk is already in the document via
        // direct-commit: swap it for the picked candidate, then freeze.
        let old = session.committedBengali
        resetComposing()
        if chosen != old {
            for _ in 0..<DocumentEdit.deletionSteps(for: old) {
                textDocumentProxy.deleteBackward()
            }
            if !chosen.isEmpty {
                textDocumentProxy.insertText(chosen)
            }
        }
        HapticManager.shared.candidateSelected()
    }

    /// Long press on a live candidate: add it to the favourites list without
    /// touching the composition, so the user can keep typing the word.
    private func saveCandidateAsFavourite(at index: Int) {
        guard !session.isShowingPinnedKeywords,
              let choice = session.barChoice(at: index),
              case .engineCandidate(let engineIndex) = choice,
              engineIndex < session.candidates.count else { return }
        let keyword = session.candidates[engineIndex]

        let result = PinnedKeywordsStore.add(keyword)
        session.pinnedKeywords = PinnedKeywordsStore.current()
        HapticManager.shared.keyPress(isAction: true)

        let notice = InputSession.FavouriteNotice(result: result, keyword: keyword)
        session.favouriteNotice = notice
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            // A newer long press owns the bar now; let its own timer clear it.
            guard let self, self.session.favouriteNotice?.id == notice.id else { return }
            self.session.favouriteNotice = nil
        }
    }

    /// Freeze the composition before an engine/layout transition. With the
    /// direct-commit model the displayed Bengali chunk is already in the
    /// document, so this only closes the engine session and clears keyboard
    /// state — it never inserts text (which would duplicate).
    private func commitActiveComposition() {
        let engine = engineLoader?.engineIfLoaded()

        guard session.hasActiveSession else {
            engine?.finishSession()
            resetComposing()
            return
        }

        // English input is inserted directly on every keypress; its candidate
        // state is advisory only, so there is nothing to commit here.
        if session.layout == .english {
            resetComposing()
            return
        }

        // Same as space: the word is already in the document, and only an
        // explicit tap should teach riti a selection.
        engine?.finishSession()

        // Repair-only fallback: if no Bengali was ever displayed for this
        // composition (e.g. desync), insert the resolved candidate so the
        // word isn't lost on the field/layout switch.
        let chosen = router?.resolveCurrentCandidate() ?? session.preEditText
        if session.committedBengali.isEmpty, !chosen.isEmpty {
            textDocumentProxy.insertText(chosen)
        }
        resetComposing()
    }

    private func discardStaleCompositionState() {
        pendingReconcile?.cancel()
        pendingReconcile = nil
        engineLoader?.engineIfLoaded()?.finishSession()
        resetComposing()
    }

    // MARK: - Voice typing

    /// The `VoiceTypingController`, made on first use. Typed loosely because
    /// the controller exists only on iOS 26 and later.
    private var voiceController: AnyObject?

    /// Show the microphone only where it can work: iOS 26+, turned on in
    /// settings, Full Access granted (the recorder needs it), and never in a
    /// password field.
    private func syncVoiceAvailability() {
        let available = VoiceTypingStore.isSupportedOS
            && VoiceTypingStore.isEnabled()
            && hasFullAccess
            && textDocumentProxy.isSecureTextEntry != true
            && !session.hostKeyboardContext.isDigitPad
        // `@Observable` notifies on every write; this runs on every keystroke.
        if session.voice.isAvailable != available {
            session.voice.isAvailable = available
        }
        if !available, session.voice.isActive {
            cancelVoiceTyping()
        }
    }

    private func handleVoice(_ command: VoiceCommand) {
        guard #available(iOS 26.0, *) else { return }
        let controller = voiceTyping()
        switch command {
        case .start:
            // Freeze the word being typed; the spoken words go after it.
            commitActiveComposition()
            spacebarSpaceIsRetractable = false
            HapticManager.shared.keyPress(isAction: true)
            controller.start()
        case .cancel:
            HapticManager.shared.keyPress(isAction: true)
            controller.cancel()
        case .finish:
            controller.finish()
        }
    }

    @available(iOS 26.0, *)
    private func voiceTyping() -> VoiceTypingController {
        if let existing = voiceController as? VoiceTypingController { return existing }
        let controller = VoiceTypingController(state: session.voice, host: view)
        controller.onText = { [weak self] text in
            self?.insertDictation(text)
        }
        controller.openSetup = { [weak self] in
            guard let self else { return false }
            return ContainingAppOpener.open(VoiceTypingStore.setupURL, from: self)
        }
        controller.wantsBengaliScript = { [weak self] in
            guard let self else { return false }
            return self.session.layout != .english
        }
        voiceController = controller
        return controller
    }

    private func cancelVoiceTyping() {
        guard #available(iOS 26.0, *), let controller = voiceController as? VoiceTypingController else { return }
        controller.cancel()
    }

    /// Put the spoken words at the cursor, with a space before them unless
    /// the cursor already follows one (or starts the field).
    private func insertDictation(_ text: String) {
        noteSelfEdit()
        spacebarSpaceIsRetractable = false
        commitActiveComposition()

        isDispatching = true
        defer { isDispatching = false }

        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let needsSpace = before.last.map { !$0.isWhitespace } ?? false
        textDocumentProxy.insertText((needsSpace ? " " : "") + text)
        HapticManager.shared.candidateSelected()
    }

    // MARK: - Text-document callbacks

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        updateBackgroundTheme()
        syncHostKeyboardType()
        syncVoiceAvailability()
        reconcileExternalChange()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        reconcileExternalChange()
    }

    /// Freeze the composition when the host document diverged from what the
    /// keyboard inserted (cursor move, host autocorrect/rewrite, field
    /// change, dictation). Our own recent edits still end with
    /// `committedBengali`, so they pass the suffix check and keep state —
    /// this is what makes the check safe against async callbacks for our
    /// own `insertText` / `deleteBackward` batches (guarded separately by
    /// `isDispatching` for the synchronous case).
    private func reconcileExternalChange() {
        guard !isDispatching, session.hasActiveSession else { return }

        // A missing context on its own is not evidence that anything changed.
        // The proxy reports nil for a beat after our own edit lands, and secure
        // fields never report one at all. Treating nil as "the host rewrote the
        // text" tore down the composition on the first letter of every word —
        // the engine restarted each time, so suggestions and multi-letter
        // conjuncts never worked. Nil with an empty document is different: the
        // host cleared the field. `hasLost` tells the two apart.
        guard compositionLooksLost() else { return }
        // Not recognised — but a mismatch on its own is not evidence of
        // anything. `documentContextBeforeInput` trails the keyboard's own
        // edits, and at the start of a word there is nothing of that word in it
        // to match at all, so the first letter of every word mismatched
        // whenever the host was a beat behind. Discarding there tore the
        // composition down mid-word, which is precisely what turns `bangla`
        // into "বআংলা" and stops `স্ব` ever forming: riti only builds a
        // conjunct out of consonants it sees inside a single session.
        //
        // So ask again once the host has gone quiet.
        scheduleReconcileConfirmation()
    }

    /// Whether the host's current report no longer shows the word being
    /// composed in front of the cursor.
    private func compositionLooksLost() -> Bool {
        composingHistory.hasLost(
            contextBeforeInput: textDocumentProxy.documentContextBeforeInput,
            documentHasText: textDocumentProxy.hasText
        )
    }

    /// Look again after the host has had time to catch up. Any edit of our own
    /// in the meantime cancels the check — during a burst of typing it
    /// therefore never runs, which is the whole point.
    private func scheduleReconcileConfirmation() {
        pendingReconcile?.cancel()
        let generation = selfEditGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingReconcile = nil
            guard generation == self.selfEditGeneration else { return }
            self.resolveReconcileNow()
        }
        pendingReconcile = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reconcileSettleDelay, execute: work)
    }

    /// The second look. Only a context that still disagrees once the host is
    /// quiet counts as the cursor having moved, the host having rewritten the
    /// text, or dictation having taken over.
    private func resolveReconcileNow() {
        pendingReconcile?.cancel()
        pendingReconcile = nil

        guard !isDispatching, session.hasActiveSession else { return }
        guard compositionLooksLost() else { return }

        // Never delete across the new cursor. The already-inserted word stays
        // as-is; the next keystroke starts a fresh composition.
        discardStaleCompositionState()
    }
}
