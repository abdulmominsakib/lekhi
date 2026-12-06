//
//  SuggestionBarView.swift
//  LekhiKeyboard
//
//  The candidate bar above the key grid.
//
//  Matches the reference design: three equal cells across the full plate
//  width, centred 17 pt text, and a pair of short hairline dividers on the
//  thirds. The dividers are hidden while there is nothing to suggest — in
//  the old build they hung in an otherwise empty bar and read as a glitch.
//
//  With more than three items — the idle favourites and everyday phrases, or
//  the many readings the engine offers for one word — the same strip scrolls,
//  its cells narrowed just enough that the fourth peeks in from the trailing
//  edge to show there is more to swipe to.
//
//  Voice typing shares the strip: a microphone at its trailing edge, and
//  while listening the voice panel takes the candidates' place.
//
//  Motion follows `Motion`: no-bounce springs, things in place grow from 96%
//  as they fade in and leave a fifth quicker.
//

import SwiftUI

public struct SuggestionBarView: View {

    /// Candidates to display. Three or fewer fill fixed thirds; more scroll.
    public let candidates: [String]

    /// Raw input buffer for displaying the phonetic quote (e.g. "ami").
    public let rawBuffer: String

    /// Index of the currently highlighted candidate.
    public let selectedIndex: Int

    /// Color palette from the active theme.
    public let palette: KeyboardColorPalette

    /// Confirmation to show in place of the candidates, if any.
    public let notice: InputSession.FavouriteNotice?

    /// Callback when the user taps the candidate at `index`.
    public let onTap: (Int) -> Void

    /// Callback when the user long-presses the candidate at `index`.
    /// `nil` turns long press off.
    public let onLongPress: ((Int) -> Void)?

    /// Voice typing's state; `nil` leaves the microphone out.
    public let voice: VoiceTypingState?

    /// Voice typing's commands (microphone, ✕, ✓).
    public let onVoice: ((VoiceCommand) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        candidates: [String],
        rawBuffer: String = "",
        selectedIndex: Int = 0,
        palette: KeyboardColorPalette = Theme.palette,
        notice: InputSession.FavouriteNotice? = nil,
        onTap: @escaping (Int) -> Void,
        onLongPress: ((Int) -> Void)? = nil,
        voice: VoiceTypingState? = nil,
        onVoice: ((VoiceCommand) -> Void)? = nil
    ) {
        self.candidates = candidates
        self.rawBuffer = rawBuffer
        self.selectedIndex = selectedIndex
        self.palette = palette
        self.notice = notice
        self.onTap = onTap
        self.onLongPress = onLongPress
        self.voice = voice
        self.onVoice = onVoice
    }

    /// How much of the fourth cell shows when the bar scrolls.
    private static let scrollPeek: CGFloat = 28

    private var hasAnyCandidate: Bool {
        candidates.contains { !$0.isEmpty }
    }

    private var isVoiceActive: Bool { voice?.isActive ?? false }

    private var showsMicrophone: Bool {
        (voice?.isAvailable ?? false) && onVoice != nil
    }

    public var body: some View {
        let voiceActive = isVoiceActive
        let covered = notice != nil || voiceActive

        ZStack {
            HStack(spacing: 0) {
                cells
                if showsMicrophone {
                    microphoneButton
                        .transition(Motion.inPlace(reduceMotion))
                }
            }
            .opacity(covered ? 0 : 1)
            .scaleEffect(covered && !reduceMotion ? Motion.arrivalScale : 1)
            .allowsHitTesting(!covered)

            if let notice, !voiceActive {
                FavouriteNoticeView(notice: notice, palette: palette)
                    .transition(Motion.inPlace(reduceMotion))
            }

            if voiceActive, let voice, let onVoice {
                VoicePanelView(voice: voice, palette: palette, onCommand: onVoice)
                    .transition(Motion.inPlace(reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.candidateBarBackground)
        // Dividers come and go with the words: in over 0.25 s, out over 0.2.
        .animation(.easeOut(duration: hasAnyCandidate ? 0.25 : 0.2), value: hasAnyCandidate)
        .animation(notice == nil ? Motion.leave(reduceMotion) : Motion.arrive(reduceMotion), value: notice)
        .animation(voiceActive ? Motion.arrive(reduceMotion) : Motion.leave(reduceMotion), value: voiceActive)
        .animation(Motion.arrive(reduceMotion), value: showsMicrophone)
    }

    private var microphoneButton: some View {
        Button {
            onVoice?(.start)
        } label: {
            Image(systemName: "mic.fill")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(palette.candidateText.opacity(0.85))
                .frame(width: 46)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .overlay(alignment: .leading) { divider }
        .accessibilityLabel("Voice typing")
        .accessibilityHint("Speak in Bangla and it is typed in Banglish")
    }

    /// One strip for every list, short or long. Three or fewer candidates fill
    /// fixed thirds and the strip does not scroll; more narrow the cells so
    /// the fourth peeks in, and it scrolls.
    ///
    /// Both used to be separate view trees, swapped whenever the count
    /// crossed three — which it does at the start of most words — and every
    /// swap built the bar from nothing. Now the count only changes widths and
    /// whether the strip scrolls, never what the bar is made of.
    private var cells: some View {
        let scrolls = candidates.count > 3

        return GeometryReader { proxy in
            let cellWidth = scrolls
                ? max((proxy.size.width - Self.scrollPeek) / 3, 1)
                : proxy.size.width / 3

            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    // Lazy: the idle list can run to hundreds of favourites.
                    LazyHStack(spacing: 0) {
                        ForEach(0..<max(3, candidates.count), id: \.self) { i in
                            // Scrolling, a cell is a third of the bar at least
                            // and wider for a long phrase, so nothing needs
                            // cutting; fixed, it is exactly a third and long
                            // text shrinks to fit.
                            candidateCell(at: i, fitsText: scrolls)
                                .frame(width: scrolls ? nil : cellWidth)
                                .frame(minWidth: scrolls ? cellWidth : nil)
                                .overlay(alignment: .leading) {
                                    if i > 0 {
                                        divider.opacity(hasAnyCandidate ? 1 : 0)
                                    }
                                }
                        }
                    }
                }
                .scrollDisabled(!scrolls)
                // iOS 26 blurs a scroll view's content where it meets the
                // edge of the screen's safe area — in a keyboard, the whole
                // height of this strip, which left every suggestion behind
                // frosted glass. The bar has no bars to scroll under.
                .modifier(NoScrollEdgeEffect())
                // Free scrolling, not `.viewAligned`: that only stops where a
                // cell's leading edge meets the bar's, and with the peek the end
                // of the list is never such a stop — it snapped back one cell
                // short, leaving the last suggestion unreachable.
                // A new word is a new list: start it from the front, where the
                // reading already in the document sits, rather than wherever the
                // previous word's list was left scrolled to.
                //
                // Scrolled back, not rebuilt. This used to be `.id(candidates)`,
                // and the candidates change on every keystroke, so each one
                // threw the scroll view and every cell away and laid the bar out
                // from nothing — most of the layout work a keystroke cost. Cells
                // are keyed by position, so now a keystroke only changes text.
                .onChange(of: candidates) {
                    scroller.scrollTo(0, anchor: .leading)
                }
            }
        }
    }

    private var divider: some View {
        Rectangle()
            .fill(palette.candidateDivider)
            .frame(width: 0.75)
            .frame(maxHeight: .infinity)
            .padding(.vertical, 11)
    }

    @ViewBuilder
    private func candidateCell(at index: Int, fitsText: Bool = false) -> some View {
        let hasItem = index < candidates.count && !candidates[index].isEmpty
        let text = hasItem ? candidates[index] : ""

        // The literal phonetic reading is quoted, matching the design's “The”.
        let displayText: String = {
            guard hasItem else { return "" }
            if index == 0, !rawBuffer.isEmpty, text.lowercased() == rawBuffer.lowercased() {
                return "\u{201C}\(text)\u{201D}"
            }
            return text
        }()

        CandidateCell(
            text: text,
            displayText: displayText,
            hasItem: hasItem,
            isSelected: index == selectedIndex && hasItem,
            fitsText: fitsText,
            palette: palette,
            onTap: { onTap(index) },
            onLongPress: onLongPress.map { handler in { handler(index) } }
        )
    }
}

private struct CandidateCell: View {
    let text: String
    let displayText: String
    let hasItem: Bool
    let isSelected: Bool
    /// Size the cell to its text instead of shrinking or truncating it — for
    /// the scrolling strip, where a cell may be as wide as its phrase.
    var fitsText: Bool = false
    let palette: KeyboardColorPalette
    let onTap: () -> Void
    let onLongPress: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let label = ZStack {
            if isSelected {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.candidateSelectedFill)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .transition(Motion.inPlace(reduceMotion))
            }

            Text(displayText)
                .font(Theme.candidateFont)
                .foregroundStyle(palette.candidateText)
                .lineLimit(1)
                .minimumScaleFactor(fitsText ? 1 : 0.65)
                .fixedSize(horizontal: fitsText, vertical: false)
                .padding(.horizontal, fitsText ? 14 : 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .animation(isSelected ? Motion.arrive(reduceMotion) : Motion.leave(reduceMotion), value: isSelected)

        // Gestures instead of a `Button`: a long press on a Button still fires
        // its action when the finger lifts, which would insert the word the
        // user only meant to save.
        Group {
            if let onLongPress, hasItem {
                label
                    .onTapGesture(perform: onTap)
                    .onLongPressGesture(minimumDuration: 0.45, perform: onLongPress)
                    .accessibilityAction(named: "Add to favourites", onLongPress)
            } else {
                label
                    .onTapGesture {
                        guard hasItem else { return }
                        onTap()
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(hasItem ? "Suggestion \(text)" : "Empty suggestion")
        .accessibilityAction { if hasItem { onTap() } }
        .accessibilityHidden(!hasItem)
    }
}

private struct FavouriteNoticeView: View {
    let notice: InputSession.FavouriteNotice
    let palette: KeyboardColorPalette

    private var symbol: String {
        switch notice.result {
        case .added, .alreadySaved: return "star.fill"
        case .full, .invalid: return "exclamationmark.circle"
        }
    }

    private var message: String {
        switch notice.result {
        case .added: return "Added “\(notice.keyword)” to favourites"
        case .alreadySaved: return "“\(notice.keyword)” is already a favourite"
        case .full: return "Favourites are full (\(PinnedKeywordsStore.maxCount))"
        case .invalid: return "Can't save this as a favourite"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
            Text(message)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(palette.candidateText)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Capsule().fill(palette.candidateSelectedFill))
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
        .allowsHitTesting(false)
    }
}

/// Turns off iOS 26's scroll edge blur, where there is one.
private struct NoScrollEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}
