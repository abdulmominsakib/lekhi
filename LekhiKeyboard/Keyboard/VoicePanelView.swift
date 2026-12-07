//
//  VoicePanelView.swift
//  LekhiKeyboard
//
//  Takes the suggestion bar's place while voice typing: ✕ on the left, a
//  wave that moves with your voice in the middle, ✓ on the right. While AI
//  clean-up works on the text, a purple shimmer and a sparkle show it. The words
//  appear in the document when you finish, not here. The keys stay where
//  they are, so typing can carry on the moment it ends.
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

    private enum CenterKind: Equatable { case message, wave, cleanUp, failure }

    private var centerKind: CenterKind {
        switch voice.phase {
        case .idle, .preparing: return .message
        case .failed: return .failure
        case .listening, .finishing: return .wave
        case .polishing: return .cleanUp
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
        case .listening, .finishing:
            SpeakingWave(
                level: voice.level,
                settling: voice.phase == .finishing,
                color: palette.returnKeyFaceTop,
                animated: !reduceMotion
            )
            .padding(.horizontal, 4)
            .transition(Motion.inPlace(reduceMotion))
            .accessibilityElement()
            .accessibilityLabel(voice.phase == .finishing ? "Typing what you said" : "Listening")
        case .polishing:
            CleanUpShimmer(animated: !reduceMotion)
                .padding(.horizontal, 4)
                .transition(Motion.inPlace(reduceMotion))
                .accessibilityElement()
                .accessibilityLabel("Cleaning up with AI")
        }
    }

    // MARK: Trailing

    private enum TrailingKind: Equatable { case none, spinner, sparkle, done }

    private var trailingKind: TrailingKind {
        switch voice.phase {
        case .listening: return .done
        case .preparing, .finishing: return .spinner
        case .polishing: return .sparkle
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
        case .sparkle:
            Image(systemName: "sparkles")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(CleanUpShimmer.purple)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .accessibilityHidden(true)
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

/// A row of bars across the panel that moves with the voice: a ripple runs
/// through them, tallest in the middle and fading toward the ends, and grows
/// with how loud you speak. Quiet, it keeps breathing gently so it reads as
/// listening; finishing, it settles to a low line.
///
/// Under Reduce Motion the ripple stops and the bars only follow the level.
private struct SpeakingWave: View {
    let level: Float
    let settling: Bool
    let color: Color
    let animated: Bool

    private static let barWidth: CGFloat = 3
    private static let spacing: CGFloat = 3
    private static let minHeight: CGFloat = 3

    var body: some View {
        // The controller already smooths the level between audio buffers.
        let energy: CGFloat = settling ? 0 : min(1, CGFloat(level))
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !animated)) { timeline in
            let time = animated ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                draw(in: &context, size: size, time: time, energy: energy)
            }
        }
        .frame(height: 30)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval, energy: CGFloat) {
        let step = Self.barWidth + Self.spacing
        let count = max(1, Int((size.width + Self.spacing) / step))
        let used = CGFloat(count) * step - Self.spacing
        let originX = (size.width - used) / 2
        let maxHeight = size.height

        for i in 0..<count {
            // 0 at the ends, 1 in the middle.
            let position = count > 1 ? CGFloat(i) / CGFloat(count - 1) : 0.5
            let envelope = pow(sin(position * .pi), 1.6)

            // Two ripples at different speeds keep it from looking mechanical.
            let ripple = 0.5 + 0.3 * sin(time * 7.5 - Double(i) * 0.55)
                + 0.2 * sin(time * 4.3 + Double(i) * 0.9)
            let idle = settling ? 0 : 0.12 + 0.06 * sin(time * 2.2 - Double(i) * 0.35)
            let amplitude = max(idle, Double(energy) * ripple)

            let height = max(Self.minHeight, Self.minHeight + (maxHeight - Self.minHeight) * envelope * CGFloat(amplitude))
            let rect = CGRect(
                x: originX + CGFloat(i) * step,
                y: (maxHeight - height) / 2,
                width: Self.barWidth,
                height: height
            )
            let opacity = settling ? 0.35 : 0.45 + 0.55 * Double(envelope)
            context.fill(
                Path(roundedRect: rect, cornerRadius: Self.barWidth / 2),
                with: .color(color.opacity(opacity))
            )
        }
    }
}

/// AI clean-up at work: low bars shading from purple to pink, with a glow
/// that keeps sweeping across them, so it can't be mistaken for listening.
///
/// Under Reduce Motion the bars stay still.
struct CleanUpShimmer: View {
    let animated: Bool

    static let purple = Color(red: 127 / 255, green: 119 / 255, blue: 221 / 255)
    private static let pink = (red: 212.0 / 255, green: 83.0 / 255, blue: 126.0 / 255)

    private static let barWidth: CGFloat = 3
    private static let spacing: CGFloat = 3
    private static let minHeight: CGFloat = 3
    /// Seconds for the glow to cross the bar once.
    private static let sweep: Double = 2.3

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !animated)) { timeline in
            let time = animated ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                draw(in: &context, size: size, time: time)
            }
        }
        .frame(height: 30)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let step = Self.barWidth + Self.spacing
        let count = max(1, Int((size.width + Self.spacing) / step))
        let used = CGFloat(count) * step - Self.spacing
        let originX = (size.width - used) / 2
        let maxHeight = size.height
        // The glow starts just off the left and leaves just off the right.
        let center = animated ? time.truncatingRemainder(dividingBy: Self.sweep) / Self.sweep * 1.4 - 0.2 : 0.5

        for i in 0..<count {
            let position = count > 1 ? CGFloat(i) / CGFloat(count - 1) : 0.5
            let envelope = pow(sin(position * .pi), 1.6)
            let glow = animated ? exp(-pow((Double(position) - center) / 0.09, 2)) : 0.4

            let height = Self.minHeight + 2 * envelope + maxHeight * 0.55 * envelope * CGFloat(glow)
            let rect = CGRect(
                x: originX + CGFloat(i) * step,
                y: (maxHeight - height) / 2,
                width: Self.barWidth,
                height: height
            )
            context.fill(
                Path(roundedRect: rect, cornerRadius: Self.barWidth / 2),
                with: .color(Self.shade(at: Double(position)).opacity(0.25 + 0.75 * glow))
            )
        }
    }

    /// Purple on the left to pink on the right.
    private static func shade(at t: Double) -> Color {
        Color(
            red: 127 / 255 + (pink.red - 127 / 255) * t,
            green: 119 / 255 + (pink.green - 119 / 255) * t,
            blue: 221 / 255 + (pink.blue - 221 / 255) * t
        )
    }
}
