import SwiftUI

/// Connect a model (first run) and Settings → Provider (PRD A1, B3, B4).
struct ModelSettingsView: View {
    enum Mode { case firstRun, settings }

    var mode: Mode
    /// Called by Continue / Later in the first run.
    var onFinish: () -> Void = {}

    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale

    @State private var apiKey = ""
    @State private var showKey = false
    @State private var testing = false
    @State private var testResult: Result<String, LLMError>?

    private var provider: LLMProvider? { model.catalog.provider(id: settings.providerID) }
    private var chinese: Bool { locale.language.languageCode?.identifier == "zh" }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Group {
                Section("Provider") {
                    Picker("Provider", selection: $settings.providerID) {
                        ForEach(model.catalog.providers) { item in
                            Text(item.displayName(chinese: chinese)).tag(item.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .onChange(of: settings.providerID) { _, newID in
                        applyDefaults(for: newID)
                    }
                }

                Section("Model") {
                    if provider?.isCustom ?? true {
                        TextField("Base URL", text: $settings.baseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    if let options = provider?.models, !options.isEmpty {
                        Picker("Model", selection: $settings.model) {
                            ForEach(options) { option in
                                Text(option.displayName).tag(option.id)
                            }
                        }
                    } else {
                        TextField("Model", text: $settings.model)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                Section {
                    HStack {
                        Group {
                            if showKey {
                                TextField("API key", text: $apiKey)
                            } else {
                                SecureField("API key", text: $apiKey)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .onSubmit(saveKey)
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(showKey ? Text("Hide key") : Text("Show key"))
                    }
                    HStack {
                        Button("Test") { Task { await test() } }
                            .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty || testing)
                        Spacer()
                        testStatus
                    }
                } header: {
                    HStack {
                        Text("API key")
                        Spacer()
                        if AppConfig.Features.showsKeyConsoleLinks, let url = provider?.keyConsoleURL {
                            Button("Get a key") { openURL(url) }
                                .font(.footnote)
                                .textCase(nil)
                        }
                    }
                }

                if mode == .firstRun {
                    Section {
                        Button("Later") { onFinish() }
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .listRowBackground(Warmth.card)
        }
        .warmPage()
        .navigationTitle(Text("Connect a model"))
        .navigationBarTitleDisplayMode(mode == .firstRun ? .large : .inline)
        .onAppear { apiKey = model.apiKey }
        .onDisappear(perform: saveKey)
        .safeAreaInset(edge: .bottom) {
            if mode == .firstRun {
                Button {
                    saveKey()
                    onFinish()
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.prominent)
                .controlSize(.large)
                .disabled(!isTestSuccessful)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder private var testStatus: some View {
        if testing {
            ProgressView()
        } else if let testResult {
            switch testResult {
            case .success(let modelName):
                Label("\(modelName) replied", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.footnote)
            case .failure(let error):
                Label { Text(error.message) } icon: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        }
    }

    private var isTestSuccessful: Bool {
        if case .success = testResult { return true }
        return false
    }

    private func applyDefaults(for providerID: String) {
        guard let provider = model.catalog.provider(id: providerID) else { return }
        if let base = provider.baseUrl, !base.isEmpty { settings.baseURL = base }
        if let modelID = provider.defaultModelId, !modelID.isEmpty { settings.model = modelID }
        testResult = nil
    }

    private func saveKey() {
        model.setAPIKey(apiKey)
    }

    private func test() async {
        saveKey()
        testing = true
        testResult = await model.testConnection()
        testing = false
    }
}
