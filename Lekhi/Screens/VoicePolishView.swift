//
//  VoicePolishView.swift
//  Lekhi
//
//  Settings › Voice Typing › AI Clean-up: where dictated text goes to be
//  written out properly, with which key, model and prompt, and a place to try
//  it. The keyboard reads these at the end of each dictation.
//

import SwiftUI

struct VoicePolishView: View {

    @State private var settings = VoicePolishStore.current()
    @State private var apiKey = ""
    @State private var keySaved = true
    @State private var askingConsent = false
    @State private var newPrompt: VoicePolishPrompt?

    private var enabled: Binding<Bool> {
        Binding(
            get: { settings.isEnabled },
            set: { on in
                // Nothing is sent before the user has agreed to where it goes.
                if on { askingConsent = true } else { settings.isEnabled = false }
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle("AI Clean-up", isOn: enabled)
                if settings.isEnabled, !settings.isReady(apiKey: apiKey) {
                    Label(missing, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text("When you finish speaking, the text goes to \(settings.destination), where an AI model fixes misheard words, spelling and punctuation before it is typed. The audio stays on this iPhone, and so does everything you type on the keys. If the model can't be reached, Lekhi types its own version.")
            }

            providerSection
            promptSection

            Section {
                Picker("Wait at Most", selection: $settings.timeout) {
                    ForEach(VoicePolishSettings.timeoutChoices, id: \.self) { seconds in
                        Text("\(Int(seconds)) seconds").tag(seconds)
                    }
                }
            } footer: {
                Text("After this, Lekhi types its own version instead.")
            }

            VoicePolishTrySection(settings: settings, apiKey: apiKey)
        }
        .navigationTitle("AI Clean-up")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            settings = VoicePolishStore.current()
            apiKey = VoicePolishKeychain.key(for: settings.provider)
        }
        .onChange(of: settings) { _, new in VoicePolishStore.set(new) }
        .alert("Send dictated text to \(settings.destination)?", isPresented: $askingConsent) {
            Button("Cancel", role: .cancel) {}
            Button("Allow") { settings.isEnabled = true }
        } message: {
            Text("The text of everything you voice type will be sent to \(settings.destination) and the AI model you choose, under their privacy policies. Audio is never sent.")
        }
        .sheet(item: $newPrompt) { prompt in
            NavigationStack {
                VoicePolishPromptEditor(prompt: prompt, isNew: true) { saved in
                    settings.save(saved)
                    settings.selectedPromptID = saved.id
                }
            }
        }
    }

    private var missing: String {
        if settings.baseURL == nil { return "Enter the server's address to start." }
        if settings.provider != .custom, apiKey.isEmpty { return "Add your API key to start." }
        return "Choose a model to start."
    }

    // MARK: Provider

    private var providerSection: some View {
        Section {
            Picker("Provider", selection: $settings.provider) {
                ForEach(VoicePolishProvider.allCases) { Text($0.displayName).tag($0) }
            }
            .onChange(of: settings.provider) { _, provider in
                apiKey = VoicePolishKeychain.key(for: provider)
                keySaved = true
            }

            if settings.provider == .custom {
                TextField("https://api.example.com/v1", text: $settings.customBaseURL)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Base URL")
            }

            SecureField(settings.provider == .custom ? "API Key (if needed)" : "API Key", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: apiKey) { _, key in
                    // Also fires when the provider changes; its key is then
                    // already the saved one.
                    guard key != VoicePolishKeychain.key(for: settings.provider) else { return }
                    keySaved = VoicePolishKeychain.set(key, for: settings.provider)
                }

            NavigationLink {
                VoicePolishModelPicker(settings: $settings, apiKey: apiKey)
            } label: {
                LabeledContent("Model") {
                    Text(settings.model.isEmpty ? "Choose" : settings.model)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            if apiKey.isEmpty, let url = settings.provider.keyPage {
                Link(destination: url) {
                    Label("Get \(settings.provider == .openRouter ? "an OpenRouter" : settings.provider == .anthropic ? "a Claude API" : "an OpenAI API") Key",
                          systemImage: "arrow.up.right.square")
                }
            }
        } header: {
            Text("Provider")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if !keySaved {
                    Text("The key couldn't be saved to the Keychain.").foregroundStyle(.red)
                }
                switch settings.provider {
                case .anthropic:
                    Text("Use a key from the Claude Console. API use is billed separately from a Claude subscription.")
                case .openAI:
                    Text("Use a key from the OpenAI Platform. API use is billed separately from a ChatGPT subscription.")
                case .openRouter:
                    Text("One key for models from Anthropic, OpenAI, Google and others.")
                case .custom:
                    if !settings.customBaseURL.isEmpty, settings.baseURL == nil {
                        Text("Enter a full address starting with https://. Plain http:// works only for a server on your own network.")
                            .foregroundStyle(.red)
                    } else {
                        Text("Any service that speaks OpenAI's chat completions API: Groq, Ollama, LM Studio and others. Enter its base URL, usually ending in /v1.")
                    }
                }
                Text("Your key is kept in this iPhone's Keychain. The provider may charge for what you use.")
            }
        }
    }

    // MARK: Prompt

    private var promptSection: some View {
        Section {
            Picker("Prompt", selection: $settings.selectedPromptID) {
                ForEach(settings.prompts) { Text($0.name).tag($0.id) }
            }

            NavigationLink("Edit “\(settings.selectedPrompt.name)”") {
                VoicePolishPromptEditor(prompt: settings.selectedPrompt, isNew: false) { saved in
                    settings.save(saved)
                } onDelete: { prompt in
                    settings.selectedPromptID = VoicePolishPrompt.cleanUp.id
                    settings.remove(promptID: prompt.id)
                }
            }

            Button("New Prompt") {
                newPrompt = VoicePolishPrompt(name: "", text: settings.selectedPrompt.text)
            }

            TextField(
                "Add your own instructions, like “Write my name as রহিম” or “Use আপনি, not তুমি”",
                text: $settings.extraInstructions,
                axis: .vertical
            )
            .lineLimit(3...10)
            .accessibilityLabel("Your own instructions")
        } header: {
            Text("Prompt")
        } footer: {
            Text("Your own instructions are added on top of whichever prompt is selected. To change the prompt itself, edit it or make a new one.")
        }
    }
}

// MARK: - Prompt editor

/// Edits a prompt as a draft; Save keeps it.
private struct VoicePolishPromptEditor: View {

    @State private var draft: VoicePolishPrompt
    private let original: VoicePolishPrompt
    private let isNew: Bool
    private let onSave: (VoicePolishPrompt) -> Void
    private let onDelete: ((VoicePolishPrompt) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    init(
        prompt: VoicePolishPrompt, isNew: Bool,
        onSave: @escaping (VoicePolishPrompt) -> Void,
        onDelete: ((VoicePolishPrompt) -> Void)? = nil
    ) {
        _draft = State(initialValue: prompt)
        original = prompt
        self.isNew = isNew
        self.onSave = onSave
        self.onDelete = onDelete
    }

    private var builtIn: VoicePolishPrompt? {
        VoicePolishPrompt.builtIn.first { $0.id == draft.id }
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (isNew || draft != original)
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $draft.name)
            }
            Section {
                TextEditor(text: $draft.text)
                    .font(.system(size: 15))
                    .frame(minHeight: 320)
                    .accessibilityLabel("Prompt")
            } header: {
                Text("Prompt")
            } footer: {
                Text("This is everything the model is told, plus your own instructions and one line Lekhi adds: Bangla script in the Avro and Probhat layouts, Banglish in English. What you said is sent after it.")
            }
            if let builtIn {
                Button("Reset to Original") { draft = builtIn }
                    .disabled(draft == builtIn)
            } else if !isNew {
                Button("Delete Prompt", role: .destructive) { confirmingDelete = true }
            }
        }
        .navigationTitle(isNew ? "New Prompt" : "Edit Prompt")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(!isNew && draft != original)
        .interactiveDismissDisabled(draft != original)
        .toolbar {
            if isNew || draft != original {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(draft)
                    dismiss()
                }
                .disabled(!canSave)
            }
        }
        .confirmationDialog("Delete “\(original.name)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Prompt", role: .destructive) {
                dismiss()
                onDelete?(original)
            }
        }
    }
}

// MARK: - Model picker

private struct VoicePolishModelPicker: View {

    @Binding var settings: VoicePolishSettings
    let apiKey: String

    @State private var models: [VoicePolishModel] = []
    @State private var problem: String?
    @State private var isLoading = false
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private var typed: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [VoicePolishModel] {
        let words = typed.split(separator: " ")
        return models.filter { model in
            words.allSatisfy { model.id.localizedCaseInsensitiveContains($0) || model.name.localizedCaseInsensitiveContains($0) }
        }
    }

    var body: some View {
        List {
            if typed.isEmpty {
                Section {
                    if !settings.model.isEmpty {
                        row(models.first { $0.id == settings.model }
                            ?? VoicePolishModel(id: settings.model, name: settings.model, price: nil))
                    }
                    let standard = settings.provider.defaultModel
                    if !standard.isEmpty, standard != settings.model {
                        row(models.first { $0.id == standard }
                            ?? VoicePolishModel(id: standard, name: standard, price: nil), note: "Default")
                    }
                } footer: {
                    Text("Small, fast models suit dictation best: you wait for the reply each time."
                         + (models.contains { $0.price != nil } ? " Prices are per million tokens; a dictation uses roughly a thousand." : ""))
                }
            } else if !models.contains(where: { $0.id == typed }) {
                // For endpoints that don't list their models.
                Section {
                    Button("Use “\(typed)”") { choose(typed) }
                }
            }

            Section {
                if isLoading, models.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if let problem, models.isEmpty {
                    Text("\(problem). You can still type a model's ID in the search field.")
                        .foregroundStyle(.secondary)
                }
                ForEach(matches) { row($0) }
            } header: {
                if !models.isEmpty { Text("All Models") }
            }
        }
        .navigationTitle("Model")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search or enter a model ID")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                .disabled(isLoading)
        }
        .task { if models.isEmpty { await load() } }
    }

    private func row(_ model: VoicePolishModel, note: String? = nil) -> some View {
        let details = [note, model.name == model.id ? nil : model.id, model.price].compactMap { $0 }
        return Button { choose(model.id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).foregroundStyle(Color.primary)
                    if !details.isEmpty {
                        Text(details.joined(separator: " · "))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                if model.id == settings.model {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .accessibilityLabel("Selected")
                }
            }
        }
    }

    private func choose(_ id: String) {
        settings.model = id
        dismiss()
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            models = try await VoicePolisher(settings: settings, apiKey: apiKey).models()
            problem = models.isEmpty ? "No models were listed" : nil
        } catch {
            problem = ((error as? VoicePolishError) ?? .offline).message
        }
    }
}

// MARK: - Try it

private struct VoicePolishTrySection: View {

    let settings: VoicePolishSettings
    let apiKey: String

    /// The way Apple's model writes speech down, mistakes included.
    @State private var sample = "ami akta notun mobile kinte chai kintu taka nai tumi ki amake kichu taka dhar dite parba"
    @State private var bangla = true
    @State private var result: Result<String, VoicePolishError>?
    @State private var seconds: Double = 0
    @State private var isRunning = false

    var body: some View {
        Section {
            TextField("What you said, in Banglish", text: $sample, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Picker("Type In", selection: $bangla) {
                Text("বাংলা").tag(true)
                Text("Banglish").tag(false)
            }
            .pickerStyle(.segmented)
            Button { Task { await run() } } label: {
                HStack {
                    Text("Try It")
                    Spacer()
                    if isRunning { ProgressView().controlSize(.small) }
                }
            }
            .disabled(isRunning || !settings.isReady(apiKey: apiKey)
                      || sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            switch result {
            case .success(let text):
                VStack(alignment: .leading, spacing: 4) {
                    Text(text).textSelection(.enabled)
                    Text(String(format: "%.1f seconds", seconds))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            case .failure(let error):
                Label(error.message, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            case nil:
                EmptyView()
            }
        } header: {
            Text("Try It")
        } footer: {
            Text("Sends this text to \(settings.destination) with the settings above.")
        }
    }

    private func run() async {
        isRunning = true
        result = nil
        let start = Date()
        do {
            let text = try await VoicePolisher(settings: settings, apiKey: apiKey).polish(
                sample.trimmingCharacters(in: .whitespacesAndNewlines),
                as: bangla ? .bangla(bengaliDigits: BengaliDigitStore.current()) : .banglish
            )
            result = .success(text)
        } catch {
            result = .failure((error as? VoicePolishError) ?? .offline)
        }
        seconds = Date().timeIntervalSince(start)
        isRunning = false
    }
}
