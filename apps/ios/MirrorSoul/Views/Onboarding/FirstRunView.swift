import SwiftUI

/// Value-first first run (PRD A1): Welcome → Connect a model (or Later) → Chat.
struct FirstRunView: View {
    @Environment(AppSettings.self) private var settings
    @State private var path: [Step] = []

    enum Step: Hashable { case model }

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView { path.append(.model) }
                .navigationDestination(for: Step.self) { _ in
                    ModelSettingsView(mode: .firstRun) {
                        settings.onboardingDone = true
                    }
                }
        }
    }
}

struct WelcomeView: View {
    var onStart: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            BreathingMark(size: 112)
            Text(verbatim: AppConfig.displayName)
                .font(.system(.largeTitle, design: .serif).weight(.semibold))
                .padding(.top, 28)
            Text("Another self to talk to — honest, not cheerful.")
                .font(.system(.title3, design: .serif))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
            Spacer()
            // Trust, said plainly and kept short.
            VStack(alignment: .leading, spacing: 16) {
                TrustLine(symbol: "lock", text: "Your words stay on this device.")
                TrustLine(symbol: "key", text: "You hold the key. Nothing is uploaded to us.")
            }
            .warmCard(padding: 20)
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
        .background(
            ZStack {
                Warmth.background
                RadialGradient(colors: [Color.accentColor.opacity(0.14), .clear], center: .top, startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
        )
        .safeAreaInset(edge: .bottom) {
            Button(action: onStart) {
                Text("Start").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
    }
}

private struct TrustLine: View {
    var symbol: String
    var text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.body)
                .foregroundStyle(.tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
