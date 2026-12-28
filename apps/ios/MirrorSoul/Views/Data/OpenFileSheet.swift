import SwiftUI

/// Opening a file: passphrase → what's inside → replace (full backup) or merge (pack) → done.
struct OpenFileSheet: View {
    var file: Data

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .passphrase
    @State private var passphrase = ""
    @State private var valid = false
    @State private var working = false
    @State private var error: LocalizedStringKey?
    @State private var content: BackupContent?
    @State private var merged = MergeResult()

    private enum Phase { case passphrase, summary, replaced, merged }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    switch phase {
                    case .passphrase:
                        PassphraseForm(mode: .open, passphrase: $passphrase, isValid: $valid, error: error)
                            .disabled(working)
                    case .summary:
                        summary
                    case .replaced:
                        StatusBlock(symbol: "checkmark.circle", title: "Everything is back.",
                                    detail: model.canTalk ? "What was here before is kept for 7 days. You can undo this in Backup." : "What was here before is kept for 7 days. Connect your model again to talk.")
                    case .merged:
                        StatusBlock(symbol: "checkmark.circle", title: "Added to your records.",
                                    detail: "\(merged.added) new · \(merged.updated) updated · \(merged.unchanged) already here")
                    }
                }
                .id(phase)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                .padding(20)
            }
            .animation(.smooth(duration: 0.3), value: phase)
            .background(Warmth.background.ignoresSafeArea())
            .navigationTitle(Text("Restore"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if phase == .passphrase || phase == .summary {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
            .safeAreaInset(edge: .bottom) { action.padding(.horizontal, 20).padding(.bottom, 12) }
        }
        .sensoryFeedback(.success, trigger: phase) { _, now in now == .replaced || now == .merged }
        .sensoryFeedback(.error, trigger: error == nil) { _, clear in !clear }
        .interactiveDismissDisabled(working)
    }

    @ViewBuilder private var summary: some View {
        if let content {
            VStack(alignment: .leading, spacing: 16) {
                Text(content.createdAt, format: .dateTime.year().month(.wide).day().hour().minute())
                    .font(.system(.title3, design: .serif).weight(.medium))
                VStack(spacing: 12) {
                    LabeledContent { Text(content.entries.count, format: .number) } label: { Label("Records", systemImage: "book.closed") }
                    // Older files hold the conversation too.
                    if !content.messages.isEmpty {
                        LabeledContent {
                            Text(content.messages.filter { $0.role != ChatRole.event.rawValue }.count, format: .number)
                        } label: { Label("Messages", systemImage: "bubble.left") }
                    }
                }
                .warmCard()
                Label(content.kind == .full
                      ? (content.conversations.isEmpty ? "This replaces all records and settings on this device. Your chat stays."
                                                       : "This replaces all records, messages and settings on this device.")
                      : "This only adds. Nothing on this device is removed, and the newer copy of a record wins.",
                      systemImage: content.kind == .full ? "arrow.triangle.2.circlepath" : "plus.square.on.square")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
        }
    }

    @ViewBuilder private var action: some View {
        switch phase {
        case .passphrase:
            Button { Task { await open() } } label: {
                ZStack {
                    Text("Open").opacity(working ? 0 : 1)
                    if working { ProgressView() }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .disabled(!valid || working)
        case .summary:
            if content?.kind == .full {
                Button(role: .destructive, action: apply) { Text("Replace").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.large)
            } else {
                Button(action: apply) { Text("Add").frame(maxWidth: .infinity) }
                    .buttonStyle(.prominent)
            }
        case .replaced, .merged:
            Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                .buttonStyle(.prominent)
        }
    }

    private func open() async {
        working = true
        withAnimation { error = nil }
        defer { working = false }
        do {
            content = try await BackupService.open(file, passphrase: passphrase)
            passphrase = ""
            phase = .summary
        } catch BackupError.tooNew {
            withAnimation { error = "This file was made by a newer MirrorSoul. Please update the app." }
        } catch {
            withAnimation { self.error = "Wrong passphrase, or the file is damaged." }
        }
    }

    private func apply() {
        guard let content else { return }
        do {
            if content.kind == .full {
                try model.restore(content)
                phase = .replaced
            } else {
                merged = try model.merge(content)
                phase = .merged
            }
        } catch {
            self.error = "That didn't work. Your data is untouched. Check free space and try again."
        }
    }
}
