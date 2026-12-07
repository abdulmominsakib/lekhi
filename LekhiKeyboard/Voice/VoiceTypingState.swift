//
//  VoiceTypingState.swift
//  LekhiKeyboard
//
//  What the suggestion bar shows of voice typing. Kept apart from
//  `InputSession`'s candidate state so the level meter, which changes many
//  times a second, only redraws the voice panel.
//

import Foundation
import Observation

@Observable
public final class VoiceTypingState {

    public enum Phase: Equatable {
        case idle
        /// Getting ready; the message says what for ("Downloading…").
        case preparing(String)
        case listening
        /// Done was tapped; the model is settling the last words.
        case finishing
        /// AI clean-up is rewriting what was heard.
        case polishing
        case failed(String)
    }

    public var phase: Phase = .idle

    /// Whether the bar offers the microphone at all.
    public var isAvailable = false

    /// Smoothed input level, 0…1.
    public var level: Float = 0

    /// What has been heard so far, shown while listening.
    public var transcript = ""

    public var isActive: Bool { phase != .idle }

    public init() {}
}

/// What the voice panel asks the keyboard to do.
public enum VoiceCommand {
    case start
    case cancel
    case finish
}
