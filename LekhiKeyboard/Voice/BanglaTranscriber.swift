//
//  BanglaTranscriber.swift
//  LekhiKeyboard
//
//  Streams 16-bit mono PCM into Apple's on-device Bangla model and reports
//  the text as it forms. Nothing leaves the iPhone.
//

import Foundation
import AVFAudio
import Speech

@available(iOS 26.0, macOS 26.0, *)
@MainActor
final class BanglaTranscriber {

    /// Text the model has settled on, and the tail it may still revise.
    struct Transcript: Equatable {
        var settled = ""
        var volatile = ""
        var text: String { Self.join(settled, volatile) }

        static func join(_ a: String, _ b: String) -> String {
            let a = a.trimmingCharacters(in: .whitespacesAndNewlines)
            let b = b.trimmingCharacters(in: .whitespacesAndNewlines)
            if a.isEmpty { return b }
            if b.isEmpty { return a }
            return a + " " + b
        }
    }

    /// Called whenever the transcript changes.
    var onTranscript: ((Transcript) -> Void)?

    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInputRate: Double = 0
    private(set) var transcript = Transcript()

    init() {
        transcriber = BanglaSpeechModel.makeTranscriber()
        analyzer = SpeechAnalyzer(modules: [transcriber])
    }

    /// Get the model ready and start listening for audio.
    func start() async throws {
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        analyzerFormat = format
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.continuation = continuation

        let transcriber = self.transcriber
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    let text = String(result.text.characters)
                    if result.isFinal {
                        self.transcript.settled = Transcript.join(self.transcript.settled, text)
                        self.transcript.volatile = ""
                    } else {
                        self.transcript.volatile = text
                    }
                    self.onTranscript?(self.transcript)
                }
            } catch {
                // The stream ends with an error only when analysis was
                // cancelled; whatever settled so far stands.
            }
        }

        try await analyzer.start(inputSequence: stream)
    }

    /// Feed 16-bit little-endian mono samples recorded at `sampleRate`.
    func append(int16 data: Data, sampleRate: Double) {
        guard let continuation, let buffer = Self.buffer(from: data, sampleRate: sampleRate) else { return }
        guard let target = analyzerFormat, target != buffer.format else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        if converter == nil || converterInputRate != sampleRate {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converterInputRate = sampleRate
        }
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 {
            continuation.yield(AnalyzerInput(buffer: out))
        }
    }

    /// No more audio: let the model settle the rest and return the whole text.
    func finish() async -> String {
        continuation?.finish()
        continuation = nil
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        return transcript.text
    }

    /// Drop everything without waiting for a result.
    func cancel() async {
        continuation?.finish()
        continuation = nil
        await analyzer.cancelAndFinishNow()
        resultsTask?.cancel()
    }

    private static func buffer(from data: Data, sampleRate: Double) -> AVAudioPCMBuffer? {
        let frames = data.count / 2
        guard frames > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, let target = buffer.int16ChannelData?[0] else { return }
            memcpy(target, base, frames * 2)
        }
        return buffer
    }
}
