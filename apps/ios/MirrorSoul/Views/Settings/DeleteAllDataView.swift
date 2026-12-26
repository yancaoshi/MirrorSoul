import SwiftUI

/// Delete all data (PRD D9): step 1 lists what goes, step 2 requires typing `delete`.
struct DeleteAllDataView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmText = ""
    @State private var step: Int
    @FocusState private var fieldFocused: Bool

    /// The lock screen's "Forgot" goes straight to typing `delete` (PRD D8).
    init(startsAtConfirmation: Bool = false) { _step = State(initialValue: startsAtConfirmation ? 2 : 1) }

    private var confirmed: Bool {
        confirmText.trimmingCharacters(in: .whitespaces).lowercased() == "delete"
    }

    var body: some View {
        Form {
            Group {
                if step == 1 {
                    Section("Deletes from this device") {
                        Label("Conversation", systemImage: "bubble.left")
                        Label("All records", systemImage: "book.closed")
                        Label("Settings", systemImage: "gearshape")
                        Label("API key", systemImage: "key")
                        Label("App lock PIN", systemImage: "lock")
                    }
                    Section {
                        NavigationLink { BackupView() } label: { Label("Backup", systemImage: "externaldrive") }
                    }
                } else {
                    Section {
                        Text("Type delete to confirm.")
                        Text("This can't be undone.").foregroundStyle(.secondary)
                        TextField(text: $confirmText) { Text(verbatim: "delete") }
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .focused($fieldFocused)
                    }
                }
            }
            .listRowBackground(Warmth.card)
        }
        .warmPage()
        .navigationTitle(Text("Delete all data"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Group {
                if step == 1 {
                    Button {
                        step = 2
                        fieldFocused = true
                    } label: {
                        Text("Continue").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                } else {
                    Button(role: .destructive) {
                        model.deleteAllData()
                    } label: {
                        Text("Delete").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(!confirmed)
                }
            }
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }
}
