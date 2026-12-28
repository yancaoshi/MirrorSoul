import SwiftUI

/// App lock settings: on/off, when it locks, change the PIN.
struct AppLockView: View {
    @Environment(AppModel.self) private var model
    @State private var settingPIN = false

    var body: some View {
        @Bindable var lock = model.lock
        Form {
            Group {
                Section {
                    Toggle("App lock", isOn: Binding(
                        get: { lock.isEnabled },
                        set: { on in if on { settingPIN = true } else { withAnimation { lock.disable() } } }))
                } footer: {
                    Text("Keeps out anyone holding your unlocked phone. If you forget the PIN, the only way back is to delete everything here.")
                }
                if lock.isEnabled {
                    Section {
                        Picker("Lock", selection: $lock.timeout) {
                            Text("Immediately").tag(0)
                            Text("After 1 minute").tag(60)
                            Text("After 5 minutes").tag(300)
                            Text("After 15 minutes").tag(900)
                            Text("After 1 hour").tag(3600)
                        }
                        Button("Change PIN") { settingPIN = true }
                    }
                }
            }
            .listRowBackground(Warmth.card)
        }
        .warmPage()
        .navigationTitle(Text("App lock"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $settingPIN) { SetPINView() }
    }
}

private struct SetPINView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var first: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Text(first == nil ? "Choose 6 digits" : "Once more")
                    .font(.system(.title3, design: .serif).weight(.medium))
                    .contentTransition(.opacity)
                    .animation(.smooth, value: first)
                PINPad { pin in
                    guard let first else {
                        self.first = pin
                        return true
                    }
                    guard first == pin, (try? await model.lock.enable(pin: pin)) != nil else {
                        self.first = nil
                        return false
                    }
                    dismiss()
                    return true
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Warmth.background.ignoresSafeArea())
            .navigationTitle(Text("PIN"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
