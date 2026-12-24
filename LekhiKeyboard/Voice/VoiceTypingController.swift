//
//  VoiceTypingController.swift
//  LekhiKeyboard
//
//  Runs one voice-typing session: make sure the Bangla model is there, open
//  the microphone, stream into the model, and hand the text back on Done.
//

import UIKit
import AVFAudio

@available(iOS 26.0, *)
@MainActor
final class VoiceTypingController {

    private let state: VoiceTypingState
    private weak var host: UIView?

    /// Inserts the finished text into the document.
    var onText: ((String) -> Void)?

    /// Hands over to the app to allow the microphone, which a keyboard can't
    /// ask for. Returns whether the app could be opened.
    var openSetup: (() -> Bool)?

    /// Whether the finished text should be in Bengali script — in the Bangla
    /// layouts — rather than the Banglish the model writes.
    var wantsBengaliScript: (() -> Bool)?

    private var microphone: WebMicrophone?
    private var transcriber: BanglaTranscriber?
    private var isRecording = false
    private var generation = 0
    private var polishing: Task<String, Error>?
    private var savedCategory: AVAudioSession.Category?
    private var limitTimer: Timer?
    private var failureClear: DispatchWorkItem?

    /// A dictation runs at most this long before it finishes by itself, so a
    /// forgotten one never keeps the microphone open.
    private static let maxDuration: TimeInterval = 120

    init(state: VoiceTypingState, host: UIView) {
        self.state = state
        self.host = host
    }

    // MARK: Commands

    func start() {
        guard !state.isActive || isFailed else { return }
        failureClear?.cancel()
        generation += 1
        let run = generation
        state.transcript = ""
        state.level = 0

        guard VoiceTypingStore.microphoneAllowed() || MicrophonePermission.current == .granted else {
            // The app asks the moment it opens.
            if openSetup?() != true {
                fail("Open the Lekhi app › Settings › Voice Typing to allow the microphone.")
            }
            return
        }

        state.phase = .preparing("Getting ready…")
        Task {
            switch await BanglaSpeechModel.status() {
            case .unsupported:
                guard run == generation else { return }
                fail("Bangla voice typing isn't available on this iPhone.")
                return
            case .notInstalled, .downloading:
                guard run == generation else { return }
                state.phase = .preparing("Downloading the Bangla voice model…")
                do {
                    try await BanglaSpeechModel.install { [weak self] fraction in
                        guard let self, run == self.generation, fraction > 0, fraction < 1 else { return }
                        self.state.phase = .preparing("Downloading the Bangla voice model… \(Int(fraction * 100))%")
                    }
                } catch {
                    guard run == generation else { return }
                    fail("Couldn't download the Bangla voice model. Check your connection and try again.")
                    return
                }
            case .installed:
                break
            }
            guard run == generation else { return }

            let transcriber = BanglaTranscriber()
            transcriber.onTranscript = { [weak self] transcript in
                guard let self, run == self.generation else { return }
                self.state.transcript = transcript.text
            }
            do {
                try await transcriber.start()
            } catch {
                guard run == generation else { return }
                fail("The Bangla voice model couldn't start.")
                return
            }
            guard run == generation else {
                await transcriber.cancel()
                return
            }
            self.transcriber = transcriber
            openMicrophone(run: run)
        }
    }

    /// Done: stop recording, let the model settle, insert the text.
    func finish() {
        guard state.isActive, !isFailed else { return }
        guard isRecording, let microphone else {
            // Still getting ready: nothing has been said yet.
            cancel()
            return
        }
        limitTimer?.invalidate()
        state.phase = .finishing
        // The text goes in once the page has delivered its last buffer.
        microphone.stop()
    }

    func cancel() {
        generation += 1
        polishing?.cancel()
        limitTimer?.invalidate()
        failureClear?.cancel()
        let transcriber = self.transcriber
        self.transcriber = nil
        Task { await transcriber?.cancel() }
        closeMicrophone()
        state.phase = .idle
        state.transcript = ""
        state.level = 0
    }

    // MARK: Recording

    private var isFailed: Bool {
        if case .failed = state.phase { return true }
        return false
    }

    private func openMicrophone(run: Int) {
        guard let host else {
            fail("The microphone couldn't start.")
            return
        }
        configureAudioSession()
        let microphone = microphone ?? WebMicrophone(host: host)
        self.microphone = microphone
        microphone.onEvent = { [weak self] event in
            guard let self, run == self.generation else { return }
            self.handle(event, run: run)
        }
        microphone.start()
    }

    private func handle(_ event: WebMicrophone.Event, run: Int) {
        switch event {
        case .started:
            isRecording = true
            state.phase = .listening
            HapticManager.shared.candidateSelected()
            limitTimer?.invalidate()
            limitTimer = Timer.scheduledTimer(withTimeInterval: Self.maxDuration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish() }
            }
        case .samples(let data, let peak):
            transcriber?.append(int16: data, sampleRate: microphone?.sampleRate ?? 16_000)
            // Speech rarely peaks past 0.5; stretch it so the meter moves.
            let target = min(1, peak * 2.2)
            state.level = state.level * 0.55 + target * 0.45
        case .stopped:
            isRecording = false
            closeMicrophone()
            guard let transcriber else {
                state.phase = .idle
                return
            }
            self.transcriber = nil
            Task {
                let heard = await transcriber.finish().trimmingCharacters(in: .whitespacesAndNewlines)
                guard run == generation else { return }
                let (text, problem) = await written(heard)
                guard run == generation else { return }
                state.phase = .idle
                state.transcript = ""
                state.level = 0
                if !text.isEmpty {
                    onText?(text)
                }
                if let problem {
                    fail("\(problem). Typed without it.")
                }
            }
        case .failed(let message, let denied):
            isRecording = false
            closeMicrophone()
            let transcriber = self.transcriber
            self.transcriber = nil
            Task { await transcriber?.cancel() }
            if denied {
                VoiceTypingStore.recordMicrophoneAllowed(false)
                if openSetup?() == true {
                    state.phase = .idle
                    state.level = 0
                } else {
                    fail("Open the Lekhi app › Settings › Voice Typing to allow the microphone.")
                }
            } else {
                fail("The microphone couldn't start. \(message)")
            }
        }
    }

    /// What to type for the Banglish that was `heard`: cleaned up by the
    /// user's AI model if they set one up, otherwise — or if that fails, with
    /// the reason — worked out on the iPhone. A dictation is never lost to it.
    private func written(_ heard: String) async -> (text: String, problem: String?) {
        guard !heard.isEmpty else { return ("", nil) }
        let bengali = wantsBengaliScript?() == true
        let run = generation
        var problem: String?
        if let polisher = VoicePolisher.current() {
            let script: VoicePolisher.Script = bengali
                ? .bangla(bengaliDigits: BengaliDigitStore.current())
                : .banglish
            state.phase = .polishing
            let request = Task { try await polisher.polish(heard, as: script) }
            polishing = request
            do {
                return (try await request.value, nil)
            } catch {
                problem = ((error as? VoicePolishError) ?? .offline).message
            }
            guard run == generation else { return ("", nil) }
        }
        return (bengali ? await Self.bengali(heard) : heard, problem)
    }

    /// `banglish` in Bengali script, worked out off the main thread: the
    /// converter loads riti's dictionary, which takes a moment.
    private static func bengali(_ banglish: String) async -> String {
        let digits = BengaliDigitStore.current()
        return await Task.detached(priority: .userInitiated) {
            let converter = BanglishConverter()
            var text = converter.convert(banglish)
            if digits {
                text = String(text.map { BengaliDigitInput.bengaliDigit(for: $0) ?? $0 })
            }
            return text
        }.value
    }

    private func fail(_ message: String) {
        limitTimer?.invalidate()
        state.phase = .failed(message)
        state.level = 0
        let clear = DispatchWorkItem { [weak self] in
            guard let self, case .failed = self.state.phase else { return }
            self.state.phase = .idle
        }
        failureClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: clear)
    }

    /// Ends recording and gives the audio session back, so music the
    /// recording paused can carry on.
    private func closeMicrophone() {
        isRecording = false
        if let microphone {
            microphone.onEvent = nil
            microphone.tearDown()
            self.microphone = nil
        }
        restoreAudioSession()
    }

    // MARK: Audio session

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        if savedCategory == nil { savedCategory = session.category }
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        // A recording session silences haptics unless told otherwise.
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
    }

    private func restoreAudioSession() {
        guard let category = savedCategory else { return }
        savedCategory = nil
        let session = AVAudioSession.sharedInstance()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.3) {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(category)
        }
    }
}
