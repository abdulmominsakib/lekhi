//
//  VoicePanelView.swift
//  LekhiKeyboard
//
//  Takes the suggestion bar's place while voice typing: ✕ on the left, what
//  has been heard so far (or a level meter) in the middle, ✓ on the right.
//  The keys stay where they are, so typing can carry on the moment it ends.
//

import SwiftUI

struct VoicePanelView: View {

    let voice: VoiceTypingState
    let palette: KeyboardColorPalette
    let onCommand: (VoiceCommand) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            ControlButton(symbol: "xmark", label: "Cancel voice typing", filled: false, palette: palette) {
                onCommand(.cancel)
            }

            center
                .frame(maxWidth: .infinity)
                .animation(Motion.arrive(reduceMotion), value: centerKind)

            trailing
                .frame(width: 34, height: 34)
                .animation(Motion.arrive(reduceMotion), value: trailingKind)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Middle

    private enum CenterKind: Equatable { case message, meter, words, failure }

    private var centerKind: CenterKind {
        switch voice.phase {
        case .idle, .preparing: return .message
        case .failed: return .failure
        case .listening: return voice.transcript.isEmpty ? .meter : .words
        case .finishing: return .words
        }
    }

    @ViewBuilder
    private var center: some View {
        switch voice.phase {
        case .idle:
            EmptyView()
        case .preparing(let message):
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.candidateText.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .transition(Motion.inPlace(reduceMotion))
        case .failed(let message):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 13, weight: .semibold))
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(palette.candidateText)
            .transition(Motion.inPlace(reduceMotion))
        case .listening where voice.transcript.isEmpty:
            HStack(spacing: 10) {
                LevelMeter(level: voice.level, color: palette.candidateText, animated: !reduceMotion)
                Text("Speak in Bangla")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.candidateText.opacity(0.7))
            }
            .transition(Motion.inPlace(reduceMotion))
        case .listening, .finishing:
            HStack(spacing: 8) {
                if voice.phase == .listening {
                    LevelMeter(level: voice.level, color: palette.candidateText, animated: !reduceMotion, compact: true)
                }
                // The newest words matter most: cut from the front.
                Text(voice.transcript)
                    .font(Theme.candidateFont)
                    .foregroundStyle(palette.candidateText.opacity(voice.phase == .finishing ? 0.55 : 1))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .transition(Motion.inPlace(reduceMotion))
        }
    }

    // MARK: Trailing

    private enum TrailingKind: Equatable { case none, spinner, done }

    private var trailingKind: TrailingKind {
        switch voice.phase {
        case .listening: return .done
        case .preparing, .finishing: return .spinner
        case .idle, .failed: return .none
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch trailingKind {
        case .done:
            ControlButton(symbol: "checkmark", label: "Insert what you said", filled: true, palette: palette) {
                onCommand(.finish)
            }
            .transition(Motion.inPlace(reduceMotion))
        case .spinner:
            ProgressView()
                .controlSize(.small)
                .tint(palette.candidateText)
                .transition(Motion.inPlace(reduceMotion))
        case .none:
            Color.clear
        }
    }
}

/// A round ✕ or ✓ in the bar.
private struct ControlButton: View {
    let symbol: String
    let label: String
    let filled: Bool
    let palette: KeyboardColorPalette
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(filled ? palette.returnKeyForeground : palette.candidateText)
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(filled ? palette.returnKeyFaceTop : palette.candidateSelectedFill)
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(label)
    }
}

/// Shrinks a little under the finger and springs back.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.2, bounce: 0), value: configuration.isPressed)
    }
}

/// Five bars that follow the input level, tallest in the middle.
private struct LevelMeter: View {
    let level: Float
    let color: Color
    let animated: Bool
    var compact = false

    private static let weights: [CGFloat] = [0.45, 0.75, 1, 0.75, 0.45]

    var body: some View {
        let height: CGFloat = compact ? 14 : 20
        HStack(alignment: .center, spacing: 3) {
            ForEach(Self.weights.indices, id: \.self) { i in
                Capsule()
                    .fill(color.opacity(0.85))
                    .frame(width: 3, height: max(3, height * Self.weights[i] * CGFloat(level) + 3))
            }
        }
        .frame(height: height + 3)
        .animation(animated ? .spring(duration: 0.16, bounce: 0) : nil, value: level)
        .accessibilityHidden(true)
    }
}
