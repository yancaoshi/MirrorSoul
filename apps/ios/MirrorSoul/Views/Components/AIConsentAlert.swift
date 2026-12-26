import SwiftUI

/// Asks before the user's own words go to their model provider for the first time
/// (PRD B3a; App Review Guideline 5.1.2(i): disclose and get permission before sharing with third-party AI).
/// Asked once per provider; Delete all data asks again.
struct AIConsentAlert: ViewModifier {
    @Binding var isPresented: Bool
    var declineLabel: LocalizedStringKey
    var onAllow: () -> Void
    var onDecline: () -> Void

    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.alert(Text("Send to \(model.providerName)?"), isPresented: $isPresented) {
            Button("Allow") { onAllow() }
            Button(declineLabel, role: .cancel) { onDecline() }
        } message: {
            Text("Your messages and voice notes go to \(model.providerName) to get replies and sort your records. Your key, journal and settings stay on this device.")
        }
    }
}

extension View {
    func aiConsentAlert(isPresented: Binding<Bool>, declineLabel: LocalizedStringKey,
                        onAllow: @escaping () -> Void, onDecline: @escaping () -> Void = {}) -> some View {
        modifier(AIConsentAlert(isPresented: isPresented, declineLabel: declineLabel, onAllow: onAllow, onDecline: onDecline))
    }
}
