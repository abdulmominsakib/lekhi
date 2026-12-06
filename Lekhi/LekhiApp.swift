//
//  LekhiApp.swift
//  Lekhi
//
//  App entry point.
//

import SwiftUI

@main
struct LekhiApp: App {

    @AppStorage("LekhiOnboardingCompleted")
    private var onboardingCompleted: Bool = true

    /// Showing voice typing setup, opened from the keyboard's microphone.
    @State private var showsVoiceSetup = false

    init() {
        // Both targets embed the engine's data files, so nothing needs to be
        // copied at launch. Reclaim the 4 MB duplicate older builds wrote into
        // the App Group (and with it any half-written file a terminated
        // keyboard extension left behind).
        DispatchQueue.global(qos: .utility).async {
            DataPaths.removeLegacyAppGroupCopy()
        }
        // The keyboard reads the app's microphone permission from here.
        MicrophonePermission.syncRecord()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if onboardingCompleted {
                    MainTabView()
                } else {
                    OnboardingView {
                        onboardingCompleted = true
                    }
                }
            }
            .onOpenURL { url in
                if url == VoiceTypingStore.setupURL {
                    showsVoiceSetup = true
                }
            }
            .sheet(isPresented: $showsVoiceSetup) {
                VoiceSetupView { showsVoiceSetup = false }
                    .presentationDetents([.large])
            }
        }
    }
}
