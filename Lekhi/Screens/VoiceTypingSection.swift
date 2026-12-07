//
//  VoiceTypingSection.swift
//  Lekhi
//
//  Settings › Voice Typing: turn the keyboard's microphone on or off, allow
//  the microphone (an extension can't ask), and get Apple's Bangla speech
//  model ready ahead of the first dictation.
//

import SwiftUI

struct VoiceTypingSection: View {

    @State private var enabled = VoiceTypingStore.isEnabled()
    @State private var microphone = MicrophonePermission.current
    @State private var model: ModelState = .checking
    @State private var polishing = VoicePolishStore.current().isEnabled
    @Environment(\.scenePhase) private var scenePhase

    private enum ModelState: Equatable {
        case checking
        case unsupported
        case notInstalled
        case downloading(Double?)
        case installed
        case failed
    }

    var body: some View {
        Section {
            if VoiceTypingStore.isSupportedOS {
                Toggle("Microphone in Suggestion Bar", isOn: $enabled)
                    .onChange(of: enabled) { _, on in
                        VoiceTypingStore.setEnabled(on)
                    }

                if enabled {
                    microphoneRow
                    modelRow
                    NavigationLink {
                        VoicePolishView()
                    } label: {
                        LabeledContent {
                            Text(polishing ? "On" : "Off")
                        } label: {
                            Label("AI Clean-up", systemImage: "sparkles")
                        }
                    }
                    .onAppear { polishing = VoicePolishStore.current().isEnabled }
                }
            } else {
                Label("Voice typing needs iOS 26 or later.", systemImage: "mic.slash")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Voice Typing")
        } footer: {
            Text("Tap the microphone in the suggestion bar and speak Bangla. In the Avro and Probhat layouts Lekhi types it in Bangla, like “আমি ভালো আছি”; in English, in Banglish, like “ami bhalo achi”. Speech is recognised on this iPhone by Apple's Bangla model, and audio never leaves it. AI Clean-up can make the text more precise with an AI model you choose. Needs Full Access.")
        }
        .task { await refreshModel() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            microphone = MicrophonePermission.current
            MicrophonePermission.syncRecord()
        }
    }

    // MARK: Microphone

    @ViewBuilder
    private var microphoneRow: some View {
        HStack {
            Label("Microphone", systemImage: "mic")
            Spacer()
            switch microphone {
            case .granted:
                status("Allowed", ok: true)
            case .undetermined:
                Button("Allow") {
                    Task {
                        await MicrophonePermission.request()
                        microphone = MicrophonePermission.current
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            case .denied:
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url)
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
    }

    // MARK: Model

    @ViewBuilder
    private var modelRow: some View {
        HStack {
            Label("Bangla Voice Model", systemImage: "waveform")
            Spacer()
            switch model {
            case .checking:
                ProgressView().controlSize(.small)
            case .unsupported:
                status("Not available", ok: false)
            case .installed:
                status("Ready", ok: true)
            case .downloading(let fraction):
                if let fraction {
                    ProgressView(value: fraction)
                        .frame(width: 80)
                } else {
                    ProgressView().controlSize(.small)
                }
            case .notInstalled, .failed:
                Button(model == .failed ? "Try Again" : "Download") {
                    Task { await download() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func status(_ text: String, ok: Bool) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "xmark.circle")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(ok ? Color.green : .secondary)
    }

    private func refreshModel() async {
        guard #available(iOS 26.0, *) else {
            model = .unsupported
            return
        }
        switch await BanglaSpeechModel.status() {
        case .unsupported: model = .unsupported
        case .notInstalled: model = .notInstalled
        case .downloading: model = .downloading(nil)
        case .installed: model = .installed
        }
    }

    private func download() async {
        guard #available(iOS 26.0, *) else { return }
        model = .downloading(nil)
        do {
            try await BanglaSpeechModel.install { fraction in
                model = .downloading(fraction)
            }
            await refreshModel()
        } catch {
            model = .failed
        }
    }
}
