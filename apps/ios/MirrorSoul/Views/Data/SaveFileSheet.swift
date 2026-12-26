import SwiftUI

/// Passphrase → encrypt and verify → hand the file over. Used by full backups and packs.
struct SaveFileSheet: View {
    var title: LocalizedStringKey
    var make: (String) async throws -> URL
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .passphrase
    @State private var passphrase = ""
    @State private var valid = false
    @State private var error: LocalizedStringKey?
    @State private var file: URL?
    @State private var sharing = false

    private enum Phase { case passphrase, working, ready, saved }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    switch phase {
                    case .passphrase:
                        PassphraseForm(mode: .create, passphrase: $passphrase, isValid: $valid, error: error)
                    case .working:
                        status(symbol: nil, title: "Locking it up…", detail: "Encrypting, then opening it once to make sure it works.")
                    case .ready:
                        status(symbol: "lock.doc", title: "Checked, and it opens.", detail: "\(size) · Choose where to keep it.")
                    case .saved:
                        status(symbol: "checkmark.circle", title: "Kept safe.", detail: "Only your passphrase opens it.")
                    }
                }
                .id(phase)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                .padding(20)
            }
            .animation(.smooth(duration: 0.3), value: phase)
            .background(Warmth.background.ignoresSafeArea())
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if phase == .passphrase || phase == .ready {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
            .safeAreaInset(edge: .bottom) { action.padding(.horizontal, 20).padding(.bottom, 12) }
        }
        .sensoryFeedback(.success, trigger: phase) { _, now in now == .ready || now == .saved }
        .interactiveDismissDisabled(phase == .working)
        .sheet(isPresented: $sharing) {
            if let file {
                ShareSheet(url: file) { completed in
                    sharing = false
                    if completed {
                        phase = .saved
                        onSaved()
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .onDisappear { if let file { try? FileManager.default.removeItem(at: file) } }
    }

    private var size: String {
        let bytes = file.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
        return Int64(bytes).fileSize
    }

    @ViewBuilder private var action: some View {
        switch phase {
        case .passphrase:
            Button { Task { await create() } } label: { Text("Create").frame(maxWidth: .infinity) }
                .buttonStyle(.prominent)
                .disabled(!valid)
        case .working:
            EmptyView()
        case .ready:
            Button { sharing = true } label: { Text("Save").frame(maxWidth: .infinity) }
                .buttonStyle(.prominent)
        case .saved:
            Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                .buttonStyle(.prominent)
        }
    }

    private func create() async {
        error = nil
        phase = .working
        do {
            file = try await make(passphrase)
            passphrase = ""
            phase = .ready
        } catch {
            self.error = "That didn't work. Your data is untouched. Check free space and try again."
            phase = .passphrase
        }
    }

    private func status(symbol: String?, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        StatusBlock(symbol: symbol, title: title, detail: detail)
    }
}

/// Symbol (or spinner), one line, one quieter line.
struct StatusBlock: View {
    var symbol: String?
    var title: LocalizedStringKey
    var detail: LocalizedStringKey

    var body: some View {
        VStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.tint)
                    .frame(height: 64)
            } else {
                ProgressView().controlSize(.large).frame(height: 64)
            }
            Text(title).font(.system(.title3, design: .serif).weight(.medium))
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 32)
    }
}
