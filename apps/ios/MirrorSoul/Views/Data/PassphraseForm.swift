import SwiftUI
import UIKit

/// Passphrase entry shared by backup, pack and restore (BACKUP.md §5). Never stored by the app.
struct PassphraseForm: View {
    enum Mode { case create, open }

    var mode: Mode
    @Binding var passphrase: String
    /// True when the passphrase can be used: strong enough and repeated correctly, or simply present when opening.
    @Binding var isValid: Bool
    var error: LocalizedStringKey?

    @State private var repeated = ""
    @State private var visible = false
    @State private var copied = false
    @FocusState private var focus: Field?

    private enum Field { case first, second }
    private var strength: PassphraseStrength { .of(passphrase) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Passphrase", text: $passphrase, field: .first)
            if mode == .create {
                field("Repeat", text: $repeated, field: .second)
                HStack(spacing: 12) {
                    StrengthBar(strength: passphrase.isEmpty ? nil : strength)
                    Spacer()
                    Button {
                        passphrase = PassphraseStrength.generate()
                        repeated = passphrase
                        visible = true
                        focus = nil
                        copied = false
                    } label: {
                        Label("Generate", systemImage: "dice")
                    }
                    if visible, !passphrase.isEmpty {
                        Button {
                            // Stays off other devices and leaves the clipboard after two minutes.
                            UIPasteboard.general.setItems([["public.utf8-plain-text": passphrase]],
                                                          options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                            copied = true
                        } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .contentTransition(.symbolEffect(.replace))
                                .frame(minWidth: 32, minHeight: 32)
                        }
                        .accessibilityLabel(copied ? Text("Copied") : Text("Copy"))
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .font(.footnote.weight(.medium))
                .sensoryFeedback(.success, trigger: copied) { _, now in now }
                Label("If you forget this passphrase, nobody can open the file, including us. Keep it in a password manager.",
                      systemImage: "key")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.smooth(duration: 0.25), value: visible)
        .animation(.smooth(duration: 0.25), value: strength)
        .onChange(of: passphrase + "\u{0}" + repeated, initial: true) {
            isValid = mode == .open ? !passphrase.isEmpty : (strength > .weak && passphrase == repeated)
        }
        .onAppear { focus = .first }
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>, field: Field) -> some View {
        HStack {
            Group {
                if visible { TextField(title, text: text) } else { SecureField(title, text: text) }
            }
            .textContentType(mode == .create ? .newPassword : .password)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focus, equals: field)
            if field == .first {
                Button { visible.toggle() } label: {
                    Image(systemName: visible ? "eye.slash" : "eye")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(visible ? Text("Hide") : Text("Show"))
            } else if !repeated.isEmpty {
                Image(systemName: repeated == passphrase ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(repeated == passphrase ? Color.green : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .accessibilityLabel(repeated == passphrase ? Text("Matches") : Text("Doesn't match"))
            }
        }
        .padding(.leading, 16)
        .frame(minHeight: 50)
        .background(Warmth.card, in: RoundedRectangle(cornerRadius: Warmth.smallRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Warmth.smallRadius, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
    }
}

private struct StrengthBar: View {
    var strength: PassphraseStrength?

    private var label: LocalizedStringKey {
        switch strength {
        case nil: return " "
        case .weak: return "Weak"
        case .fair: return "Fair"
        case .strong: return "Strong"
        }
    }

    private var color: Color { strength == .weak ? .red : (strength == .fair ? .orange : .green) }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .fill(index <= (strength?.rawValue ?? -1) ? color : Warmth.line)
                        .frame(width: 22, height: 4)
                }
            }
            Text(label).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The system share sheet ("Save to Files" included). Reports whether the file really went somewhere.
struct ShareSheet: UIViewControllerRepresentable {
    var url: URL
    var onFinish: (_ completed: Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension Int64 {
    /// "120 KB", in the user's language.
    var fileSize: String { formatted(.byteCount(style: .file)) }
}
