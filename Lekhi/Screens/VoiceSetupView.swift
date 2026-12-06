//
//  VoiceSetupView.swift
//  Lekhi
//
//  What the keyboard's microphone opens when voice typing isn't ready yet
//  (lekhi://voice-setup). A keyboard can't show iOS's microphone prompt, so
//  it hands over to the app, which asks straight away — no screen to find,
//  no button to press first — and fetches the Bangla voice model while it's
//  at it. Then it's back to the chat: the status bar's ◀ returns there.
//

import SwiftUI

struct VoiceSetupView: View {

    let onDone: () -> Void

    @State private var microphone = MicrophonePermission.current
    @State private var model: ModelState = .checking
    @Environment(\.scenePhase) private var scenePhase

    private enum ModelState: Equatable {
        case checking, unsupported, downloading(Double?), ready, failed
    }

    private static let accent = Color(red: 0.08, green: 0.54, blue: 1.0)

    private var isReady: Bool {
        microphone == .granted && model == .ready
    }

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)

            ZStack {
                Circle()
                    .fill(Self.accent.opacity(0.14))
                    .frame(width: 112, height: 112)
                Image(systemName: isReady ? "checkmark" : "mic.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(Self.accent)
                    .contentTransition(.symbolEffect(.replace))
            }

            VStack(spacing: 10) {
                Text(isReady ? "Voice typing is ready" : "Set up voice typing")
                    .font(.title2.weight(.bold))
                Text(isReady
                     ? "Go back to where you were typing and tap the microphone again."
                     : "Lekhi needs the microphone to hear you, and Apple's Bangla voice model to understand you. Both stay on this iPhone.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 12)

            VStack(spacing: 0) {
                row("Microphone", systemImage: "mic") { microphoneStatus }
                Divider().padding(.leading, 52)
                row("Bangla voice model", systemImage: "waveform") { modelStatus }
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))

            Spacer(minLength: 0)

            Button(action: onDone) {
                Text(isReady ? "Done" : "Not Now")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(isReady ? Self.accent : .gray)
            .controlSize(.large)
        }
        .padding(24)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .animation(.spring(duration: 0.3, bounce: 0), value: isReady)
        .animation(.spring(duration: 0.3, bounce: 0), value: model)
        .task { await prepare() }
        .onChange(of: scenePhase) { _, phase in
            // Back from Settings, where the microphone may have been allowed.
            guard phase == .active else { return }
            microphone = MicrophonePermission.current
            MicrophonePermission.syncRecord()
        }
    }

    // MARK: Rows

    private func row<Status: View>(_ title: String, systemImage: String, @ViewBuilder status: () -> Status) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Self.accent)
                .frame(width: 24)
            Text(title)
            Spacer()
            status()
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
    }

    @ViewBuilder
    private var microphoneStatus: some View {
        switch microphone {
        case .granted:
            done("Allowed")
        case .undetermined:
            Button("Allow") { Task { await askForMicrophone() } }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        case .denied:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Open Settings", destination: url)
                    .font(.system(size: 15, weight: .semibold))
            }
        }
    }

    @ViewBuilder
    private var modelStatus: some View {
        switch model {
        case .checking:
            ProgressView().controlSize(.small)
        case .unsupported:
            Text("Not available").foregroundStyle(.secondary)
        case .downloading(let fraction):
            if let fraction {
                ProgressView(value: fraction).frame(width: 80)
            } else {
                ProgressView().controlSize(.small)
            }
        case .ready:
            done("Ready")
        case .failed:
            Button("Try Again") { Task { await downloadModel() } }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private func done(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(.green)
    }

    // MARK: Work

    /// Ask for the microphone at once, then get the model.
    private func prepare() async {
        if microphone == .undetermined {
            await askForMicrophone()
        } else {
            MicrophonePermission.syncRecord()
        }
        await downloadModel()
    }

    private func askForMicrophone() async {
        await MicrophonePermission.request()
        microphone = MicrophonePermission.current
    }

    private func downloadModel() async {
        guard #available(iOS 26.0, *) else {
            model = .unsupported
            return
        }
        switch await BanglaSpeechModel.status() {
        case .unsupported:
            model = .unsupported
            return
        case .installed:
            model = .ready
            return
        case .notInstalled, .downloading:
            break
        }
        model = .downloading(nil)
        do {
            try await BanglaSpeechModel.install { fraction in
                model = .downloading(fraction)
            }
            model = await BanglaSpeechModel.status() == .installed ? .ready : .failed
        } catch {
            model = .failed
        }
    }
}
