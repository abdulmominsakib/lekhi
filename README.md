<p align="center">
  <img src="docs/assets/banner.jpg" alt="Lekhi (লেখি) — বাংলা লিখুন অনায়াসে" width="100%" />
</p>

# Lekhi (লেখি) — 3D Mechanical Avro Phonetic Bangla Keyboard for iOS

<div align="center">

<img src="docs/assets/app-icon.png" width="128" height="128" alt="Lekhi App Logo" style="border-radius: 28px; box-shadow: 0 8px 24px rgba(0,0,0,0.15);" />

<br/><br/>

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![Platform: iOS 17+](https://img.shields.io/badge/Platform-iOS%2017.0+-orange.svg)](https://apple.com/ios)
[![Swift: 5.10+](https://img.shields.io/badge/Swift-5.10+-red.svg)](https://swift.org)
[![Engine: OpenBangla/riti](https://img.shields.io/badge/Engine-OpenBangla%2Friti%20(MPL--2.0)-success.svg)](https://github.com/OpenBangla/riti)
[![Privacy: Offline by Default](https://img.shields.io/badge/Privacy-Offline%20by%20Default%20%26%20Zero%20Telemetry-brightgreen.svg)](https://momin.pro/lekhi-privacy-policy)

**An open-source, privacy-first, tactile 3D mechanical Avro Phonetic Bangla keyboard built natively for iPhone.**

[GitHub Repository](https://github.com/abdulmominsakib/lekhi) • [Privacy Policy](https://momin.pro/lekhi-privacy-policy) • [Developer Website](https://momin.pro)

</div>

---

## ✨ Features

- **⌨️ Avro Phonetic Typing**: Write natural Bengali using intuitive phonetic English syntax (e.g., `ami` → **আমি**, `bangla` → **বাংলা**).
- **🔊 Tactile 3D Mechanical Keycaps & Audio**: Authentic mechanical switch sound profiles (**Blue Switch (Clicky)**, **Brown Switch (Tactile)**, **Red Switch (Linear)**, **Black Switch**, and **Cream Switch**).
- **📳 Haptic Touch Engine**: Responsive, finely-tuned physical vibration for every keystroke with adjustable intensity (**Light**, **Medium**, **Strong**). Requires **Allow Full Access** — iOS does not let a custom keyboard drive the Taptic Engine without it.
- **🎙️ Bangla Voice Typing (Banglish)**: Tap the microphone in the suggestion bar and speak Bangla — Lekhi types it in Bangla script in the Avro and Probhat layouts (**আমি ভালো আছি**), and in Banglish in English (`ami bhalo achi`), the way a lot of people already chat. Speech is recognised on the iPhone by Apple's own Bangla model; audio never leaves the device. Needs iOS 26 or later and **Allow Full Access**.
- **✨ AI Clean-up (optional)**: Let an AI model fix misheard words, spelling and punctuation in what you voice type. Use your own key from [OpenRouter](https://openrouter.ai), Anthropic (Claude) or OpenAI, or any OpenAI-compatible endpoint, including one on your own network. Claude Haiku 5.5 is the default. Pick the model, edit the prompt, write new ones, or add your own instructions on top. Off until you turn it on; only the dictated text is sent, never audio, and Lekhi types its own version if the model can't be reached.
- **🔍 Apple-Style Keypress Highlight & Popups**: Native elevated character preview magnification balloons and active keypress depression on touch-down.
- **📐 Adjustable Keyboard Height**: 5 calibrated ergonomic height options (**Compact**, **Standard**, **Medium Tall**, **Tall**, and **Extra Tall**) to fit any screen size or thumb reach.
- **📚 150,000+ Word Dictionary & Smart Autocorrect**: On-device candidate suggestions with a three-card suggestion bar.
- **🔄 Multi-Layout & Spacebar Swipe**: Instant switching between **Avro Phonetic**, **Probhat Layout**, and **English** with a simple swipe on the spacebar.
- **🔢 Bengali Numerals (১, ২, ৩)**: Toggleable auto-conversion for numbers to native Bengali digits.
- **📖 Integrated Avro Cheat Sheet**: Searchable reference guide for Vowels (স্বরবর্ণ), Consonants (ব্যঞ্জনবর্ণ), Kar (কার), and Conjuncts (যুক্তবর্ণ).
- **⚡ Bangla Typing Speed Test**: Built-in speed typing practice game with live Words-Per-Minute (WPM), accuracy tracking, and time metrics.
- **🎨 Premium Theme Collection**: Classic Mechanical (Light), Onyx Mechanical (Dark), Pure AMOLED Black, Retro 80s Beige, and automatic iOS system appearance.
- **🛡️ Offline & Private by Default**: Zero telemetry, and no network requests unless you turn on AI Clean-up. Lekhi asks for **Allow Full Access** only so iOS will let it drive the Taptic Engine for key vibrations and use the microphone for voice typing. Every keystroke stays on your device.

---

## 📱 Screenshots

<p align="center">
  <img src="docs/assets/screenshots/01_bangla_likhun_onayase.jpg" alt="বাংলা লিখুন অনায়াসে — Type Bangla effortlessly" width="32%" />
  <img src="docs/assets/screenshots/02_onubhob_korun_protiti_ki.jpg" alt="অনুভব করুন প্রতিটি কি — Feel every key" width="32%" />
  <img src="docs/assets/screenshots/03_avro_shikhun_aro_shohoje.jpg" alt="অভ্র শিখুন আরও সহজে — Learn Avro faster" width="32%" />
</p>

<p align="center">
  <img src="docs/assets/screenshots/04_typing_speed_bariye_nin.jpg" alt="টাইপিং স্পিড বাড়িয়ে নিন — Boost your typing speed" width="32%" />
  <img src="docs/assets/screenshots/05_shajiye_nin_nijer_moto.jpg" alt="সাজিয়ে নিন নিজের মতো — Make it yours" width="32%" />
  <img src="docs/assets/screenshots/06_apnar_lekha_shudhu_apnar.jpg" alt="আপনার লেখা শুধুই আপনার — Your writing stays yours" width="32%" />
</p>

---

## 🏛️ Architecture

```
┌─────────────────────────────────────────────────────────────┐
│ iOS Device (iPhone running iOS 17.0+)                       │
│                                                             │
│  Lekhi Host App (SwiftUI)                                   │
│  ├─ Dashboard (HomeView)                                    │
│  ├─ Mechanical Playground (KeyboardPreviewScreen)           │
│  ├─ Avro Cheat Sheet (CheatSheetView)                       │
│  ├─ Typing Speed Practice Game (TypingSpeedGameView)        │
│  └─ Settings & Diagnostics (SettingsView / EngineInfoView)  │
│                                                             │
│  Lekhi Keyboard Extension (PlugIns/LekhiKeyboard.appex)     │
│  ├─ KeyboardViewController (UIInputViewController)          │
│  ├─ KeyboardRootView (SwiftUI 3D Keycaps & Grid)            │
│  ├─ SuggestionBarView (3-Card Candidate Selection)         │
│  ├─ InputSession & MechanicalSoundManager / HapticManager   │
│  ├─ RitiEngine (Swift FFI bridge)                           │
│  └─ RitiFFI.xcframework (statically linked Rust engine)     │
│                                                             │
│  App Group Shared Container (group.com.lekhi.ios)           │
│  └─ settings • riti remembered candidate picks              │
└─────────────────────────────────────────────────────────────┘
```

Both targets embed the engine's data files (`dictionary.json`, `autocorrect.json`, `suffix.json`, `probhat.json`) and read them from their own bundle. The App Group container (`group.com.lekhi.ios`) carries your settings from the app to the keyboard, and riti's remembered candidate picks.

---

## 🚀 Getting Started & Build Instructions

### Prerequisites
- macOS Sonoma or macOS Sequoia
- Xcode 15.0+ or Xcode 16.0+ (iOS 17.0+ SDK)
- *(Optional for Rust builds)* Rust toolchain: `rustup target add aarch64-apple-ios aarch64-apple-ios-sim`

### Step 1: Clone the Repository
```bash
git clone https://github.com/abdulmominsakib/lekhi.git
cd lekhi/Lekhi
```

### Step 2: Build the Transliteration Engine XCFramework

**Option A: Using the fast C stub (ideal for quick compilation without Rust):**
```bash
bash scripts/build_stub_xcframework.sh
```

**Option B: Compiling the full Rust engine from source:**
```bash
bash scripts/build_xcframework.sh
```

### Step 3: Open and Run in Xcode
```bash
open Lekhi.xcodeproj
```

Select the **Lekhi** scheme and choose your target simulator or connected iOS device, then press **Cmd + R** to build and run.

---

## 🛠️ Enabling the Keyboard on iOS

1. Launch the **Lekhi** app once to initialize dictionary resources.
2. Open iOS **Settings** → **General** → **Keyboard** → **Keyboards**.
3. Tap **Add New Keyboard...** and choose **Lekhi** under Third-Party Keyboards.
4. *(Optional)* Tap **Lekhi** in that list and turn on **Allow Full Access** to get key vibrations and voice typing. Everything else works without it.
5. Open any app (Notes, Messages, WhatsApp, Safari), tap the text field, and tap/hold the **🌐 globe key** to select **Lekhi**.
6. Start typing in phonetic English (e.g. `ami banglay gan gai` → **আমি বাংলায় গান গাই**)!

---

## 🔒 Privacy Guarantee

Lekhi is built with strict privacy principles:
- **No network use by default**: The only code in Lekhi that uses the network is AI Clean-up for voice typing ([`VoicePolisher.swift`](SharedKit/VoicePolisher.swift)), and it is off until you turn it on and set up a provider. It then sends the text of each dictation, with your prompt, straight to the provider you chose, under that provider's privacy policy. It never sends audio or anything you type on the keys. Your API key is kept in the iPhone's Keychain.
- **Full Access, and what it is used for**: `RequestsOpenAccess` is `true`, which iOS requires before a custom keyboard can drive the Taptic Engine for key vibrations or record from the microphone for voice typing. It is not used for anything else, apart from AI Clean-up if you turn it on. The microphone is on only while you voice type, and speech is turned into text on the iPhone by Apple's Bangla model, which iOS downloads once. Declining only turns off vibrations and voice typing — typing, suggestions and your settings all work without it.
- **Zero Keystroke Logging**: Your keystrokes never leave your phone's memory.
- **Zero Analytics / Telemetry**: No third-party SDKs or tracking pixels.

Read the full [Privacy Policy](https://momin.pro/lekhi-privacy-policy).

---

## 📄 License & Open-Source Credits

- **Lekhi App & iOS Keyboard UI**: Licensed under the **[MIT License](LICENSE)**. © 2026 [Abdul Momin Sakib](https://github.com/abdulmominsakib).
- **OpenBangla/riti**: Transliteration engine licensed under the **[Mozilla Public License 2.0 (MPL-2.0)](https://github.com/OpenBangla/riti)**.
- **Lekho (macOS)**: Original macOS reference keyboard by Abdur Rahim ([ARahim3/Lekho](https://github.com/ARahim3/Lekho)).
- **Hex**: In-keyboard voice recording approach and the suggestion bar's motion style, after [anomalyco/hex](https://github.com/anomalyco/hex) (MIT).
- **Handy**: Design of AI Clean-up, after [cjpais/Handy](https://github.com/cjpais/Handy) (MIT).

---

## 🤝 Contributing

Contributions, feature suggestions, and bug reports are welcome!
1. Fork the repository on [GitHub](https://github.com/abdulmominsakib/lekhi).
2. Create your feature branch (`git checkout -b feature/AmazingFeature`).
3. Commit your changes (`git commit -m 'Add some AmazingFeature'`).
4. Push to the branch (`git push origin feature/AmazingFeature`).
5. Open a Pull Request.

---

<div align="center">
Made with ❤️ by <a href="https://momin.pro">Abdul Momin Sakib</a>
</div>
