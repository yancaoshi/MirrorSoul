import SwiftUI
import UniformTypeIdentifiers

/// Backup & restore (UI_SPEC §4.10): the one way to keep everything if the phone is lost.
struct BackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var summary = StorageSummary()
    @State private var saving = false
    @State private var picking = false
    @State private var opened: OpenedFile?
    @State private var problem: LocalizedStringKey?
    @State private var confirmUndo = false
    @State private var canUndo = false

    private struct OpenedFile: Identifiable { let id = UUID(); var data: Data }

    var body: some View {
        Form {
            Group {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: settings.lastBackupAt == nil ? "externaldrive" : "externaldrive.badge.checkmark")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.tint)
                            .contentTransition(.symbolEffect(.replace))
                        Text(BackupStatus.text(settings.lastBackupAt))
                            .font(.system(.title3, design: .serif).weight(.medium))
                        Text("Everything lives only on this phone. A backup is the only way back if you lose it.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                Section("Included") {
                    LabeledContent { Text(summary.recordCount, format: .number) } label: { Text("Records") }
                    Toggle(isOn: Bindable(settings).backupIncludesChat) {
                        Text("Chat")
                        Text("\(summary.messageCount) messages, without photos")
                    }
                    .accessibilityIdentifier("backup.chat")
                    LabeledContent { Image(systemName: "checkmark").accessibilityLabel(Text("Included")) } label: { Text("Settings") }
                    LabeledContent { Text("Never") } label: { Text("API key") }
                }
                Section {
                    Button { picking = true } label: { Label("Restore", systemImage: "arrow.down.doc") }
                    if canUndo {
                        Button { confirmUndo = true } label: { Label("Undo restore", systemImage: "arrow.uturn.backward") }
                            .transition(.opacity)
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .listRowBackground(Warmth.card)
        }
        .warmPage()
        .navigationTitle(Text("Backup"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button { saving = true } label: { Text("Back up").frame(maxWidth: .infinity) }
                .buttonStyle(.prominent)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
        .sheet(isPresented: $saving) {
            SaveFileSheet(title: "Backup", make: { try await model.makeBackup(passphrase: $0) }) {
                withAnimation { settings.lastBackupAt = Date() }
            }
        }
        .sheet(item: $opened) { OpenFileSheet(file: $0.data) }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            read(url)
        }
        .confirmationDialog(Text("Undo restore?"), isPresented: $confirmUndo, titleVisibility: .visible) {
            Button("Undo restore", role: .destructive) {
                do { try model.undoRestore() } catch { problem = "The earlier copy can't be opened." }
            }
        } message: {
            Text("Goes back to how things were before the restore. Anything written since then is lost.")
        }
        .task(id: model.revision) {
            summary = (try? model.database.storageSummary()) ?? StorageSummary()
            withAnimation { canUndo = model.safetySnapshot.exists }
        }
    }

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        withAnimation { problem = nil }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            try BackupCrypto.validateHeader(data)
            opened = OpenedFile(data: Data(data))
        } catch BackupError.tooNew {
            withAnimation { problem = "This file was made by a newer MirrorSoul. Please update the app." }
        } catch BackupError.notABackup {
            withAnimation { problem = "This isn't a MirrorSoul file." }
        } catch {
            withAnimation { problem = "This file can't be read." }
        }
    }
}

enum BackupStatus {
    /// "Never backed up", "Backed up today", "Backed up 3 days ago".
    static func text(_ date: Date?) -> String {
        guard let date else { return String(localized: "Never backed up") }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date), to: Calendar.current.startOfDay(for: Date())).day ?? 0
        return days <= 0 ? String(localized: "Backed up today") : String(localized: "Backed up \(days) days ago")
    }
}
