import SwiftUI

enum SettingsRoute: String, Hashable {
    case mirror, theme, paper, icon, model, backup, pack, importing, manage, lock, deleteAll
}

/// Settings (UI_SPEC §4.7): rows show current values, never explanations.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale
    @State private var summary = StorageSummary()
    @State private var path: [SettingsRoute] = {
        #if DEBUG
        DeveloperLaunchOptions.settingsRoute.map { [$0] } ?? []
        #else
        []
        #endif
    }()

    private var chinese: Bool { locale.language.languageCode?.identifier == "zh" }

    var body: some View {
        @Bindable var settings = settings
        NavigationStack(path: $path) {
            Form {
                Group {
                    Section {
                        row(.mirror, "Mirror", symbol: "sparkle") { Text(settings.face.title) }
                    }

                    Section("Appearance") {
                        row(.theme, "Theme", symbol: "paintpalette") {
                            Circle()
                                .fill(Spectrum.fillColor(at: settings.hue))
                                .frame(width: 22, height: 22)
                                .accessibilityLabel(Text(Spectrum.nearestStop(to: settings.hue).name))
                        }
                        row(.paper, "Paper", symbol: "doc.richtext") { Text(settings.paper.title) }
                        row(.icon, "Icon", symbol: "app") { Text(AppIconChoice.current.title) }
                        Picker(selection: $settings.brightness) {
                            ForEach(Brightness.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        } label: { Label("Brightness", systemImage: "circle.lefthalf.filled") }
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        } label: {
                            LabeledContent {
                                Text(Locale.current.localizedString(forIdentifier: Locale.preferredLanguages.first ?? "en") ?? "")
                            } label: { Label("Language", systemImage: "globe") }
                        }
                        .tint(.primary)
                    }

                    Section("Model") {
                        row(.model, "Provider", symbol: "sparkles") { Text(providerValue) }
                    }

                    Section("Your data") {
                        row(.backup, "Backup", symbol: "externaldrive") { Text(BackupStatus.text(settings.lastBackupAt)) }
                        row(.pack, "Pack", symbol: "shippingbox") { EmptyView() }
                        row(.importing, "Import", symbol: "square.and.arrow.down") { EmptyView() }
                        row(.manage, "Manage", symbol: "tray.full") { Text(summary.totalBytes.fileSize) }
                        row(.lock, "App lock", symbol: "lock") { Text(model.lock.isEnabled ? "On" : "Off") }
                    }

                    Section("About") {
                        LabeledContent { Text(verbatim: "GPL-3.0") } label: { Text("License") }
                        #if canImport(MirrorSoulHosted) && DEBUG
                        DeveloperVersionRow()
                        #else
                        LabeledContent { Text(verbatim: AppConfig.fullVersionString) } label: { Text("Version") }
                        #endif
                        Button("Replay intro") { settings.onboardingDone = false }
                    }

                    Section {
                        NavigationLink(value: SettingsRoute.deleteAll) {
                            Text("Delete all data").foregroundStyle(.red)
                        }
                    }
                }
                .listRowBackground(Warmth.card)
            }
            .warmPage(washed: true)
            .navigationTitle(Text("Settings"))
            .navigationDestination(for: SettingsRoute.self, destination: destination)
            .task(id: model.revision) { summary = model.storageSummary() }
        }
    }

    private func row(_ route: SettingsRoute, _ title: LocalizedStringKey, symbol: String, @ViewBuilder value: () -> some View) -> some View {
        NavigationLink(value: route) {
            LabeledContent(content: value) { Label(title, systemImage: symbol) }
        }
    }

    @ViewBuilder private func destination(_ route: SettingsRoute) -> some View {
        switch route {
        case .mirror: MirrorSettingsView()
        case .theme: ThemePickerView()
        case .paper: PaperSettingsView()
        case .icon: IconSettingsView()
        case .model: ModelSettingsView(mode: .settings)
        case .backup: BackupView()
        case .pack: PackView()
        case .importing: ImportView()
        case .manage: ManageDataView()
        case .lock: AppLockView()
        case .deleteAll: DeleteAllDataView()
        }
    }

    private var providerValue: String {
        if model.usesHostedModel { return String(localized: "Built in") }
        guard model.hasAPIKey else { return String(localized: "Not connected") }
        let name = model.catalog.provider(id: settings.providerID)?.displayName(chinese: chinese) ?? settings.providerID
        return "\(name) · \(settings.model)"
    }
}
