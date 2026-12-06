//
//  VoiceTyping.swift
//  SharedKit
//
//  Shared by the app and the keyboard: whether voice typing is on, whether the
//  app has been allowed the microphone, and Apple's on-device Bangla speech
//  model.
//
//  The model is Apple's `SpeechTranscriber` for `bn_IN` (iOS 26+). It runs on
//  the iPhone; iOS downloads it once, the first time it is needed. It writes
//  what it hears in Latin letters — "ami bhalo achi" — which is how a lot of
//  people already write Bangla in chat. The English layout inserts that as it
//  is; the Bangla layouts turn it into Bengali script first, through Avro
//  (`BanglishConverter`).
//

import Foundation
import AVFAudio
import Speech

public enum VoiceTypingStore {
    private static let enabledKey = "LekhiVoiceTypingEnabled"
    private static let microphoneKey = "LekhiVoiceTypingMicrophoneAllowed"

    /// Whether the keyboard shows its microphone button. On unless turned off.
    public static func isEnabled() -> Bool {
        let d = AppGroup.defaults
        guard d.object(forKey: enabledKey) != nil else { return true }
        return d.bool(forKey: enabledKey)
    }

    public static func setEnabled(_ enabled: Bool) {
        AppGroup.defaults.set(enabled, forKey: enabledKey)
        postSettingsChanged()
    }

    /// The keyboard records under the app's microphone permission, and an
    /// extension keeps the permission it read when it launched. The app writes
    /// its own answer here so the keyboard knows without asking iOS.
    public static func microphoneAllowed() -> Bool {
        AppGroup.defaults.bool(forKey: microphoneKey)
    }

    public static func recordMicrophoneAllowed(_ allowed: Bool) {
        AppGroup.defaults.set(allowed, forKey: microphoneKey)
    }

    /// Opens the app's voice typing setup: it asks for the microphone at once
    /// and fetches the Bangla model. The keyboard goes there when its
    /// microphone is tapped before the app has been allowed one.
    public static let setupURL = URL(string: "lekhi://voice-setup")!

    /// Whether this iPhone can do voice typing at all.
    public static var isSupportedOS: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }
}

/// Apple's on-device Bangla speech model.
@available(iOS 26.0, *)
public enum BanglaSpeechModel {

    public static let locale = Locale(identifier: "bn_IN")

    public enum Status: Equatable {
        case unsupported
        case notInstalled
        case downloading
        case installed
    }

    /// A transcriber set up the way the keyboard uses it: live (volatile)
    /// results while speaking, settled ones as each phrase ends.
    public static func makeTranscriber() -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )
    }

    public static func status() async -> Status {
        guard await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil else {
            return .unsupported
        }
        switch await AssetInventory.status(forModules: [makeTranscriber()]) {
        case .installed: return .installed
        case .downloading: return .downloading
        case .supported: return .notInstalled
        default: return .unsupported
        }
    }

    /// Download and install the model if it is not already there. Reports
    /// progress from 0 to 1 when iOS gives one.
    public static func install(progress: ((Double) -> Void)? = nil) async throws {
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [makeTranscriber()]) else {
            return
        }
        var observation: NSKeyValueObservation?
        if let progress {
            observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { p, _ in
                let value = p.fractionCompleted
                DispatchQueue.main.async { progress(value) }
            }
        }
        defer { observation?.invalidate() }
        try await request.downloadAndInstall()
    }
}

/// Microphone permission, asked by the app (an extension cannot show the prompt).
public enum MicrophonePermission {
    public enum State { case undetermined, denied, granted }

    public static var current: State {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    @discardableResult
    public static func request() async -> Bool {
        let granted = await AVAudioApplication.requestRecordPermission()
        VoiceTypingStore.recordMicrophoneAllowed(granted)
        return granted
    }

    /// Keep the shared record in step with what iOS says now.
    public static func syncRecord() {
        VoiceTypingStore.recordMicrophoneAllowed(current == .granted)
    }
}
