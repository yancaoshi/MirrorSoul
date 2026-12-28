import LocalAuthentication
import SwiftUI

/// Shown over everything while the app is locked (UI_SPEC §4.13).
struct LockScreen: View {
    @Environment(AppModel.self) private var model
    @State private var forgot = false
    @State private var deleting = false

    private var lock: AppLock { model.lock }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = Int((lock.retryAt?.timeIntervalSince(context.date) ?? 0).rounded(.up))
            VStack(spacing: 28) {
                Spacer(minLength: 0)
                BreathingMark(size: 84)
                Text("Try again in \(max(wait, 1)) s")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .opacity(wait > 0 ? 1 : 0)
                if lock.needsPhonePasscode {
                    Text("Your PIN stayed on your old phone. Open with this phone's passcode, then set a new PIN in Settings.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 32)
                    Button("Open") { Task { await lock.unlockWithPhonePasscode() } }
                        .buttonStyle(.prominent)
                        .controlSize(.large)
                } else {
                    PINPad(biometrySymbol: lock.biometry.symbol, disabled: wait > 0,
                           onBiometry: { Task { await lock.unlockWithBiometrics() } },
                           onComplete: { await lock.unlock(pin: $0) })
                }
                Button("Forgot") { forgot = true }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
        .background(Warmth.background.ignoresSafeArea())
        .confirmationDialog(Text("Forgot your PIN?"), isPresented: $forgot, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleting = true }
        } message: {
            Text("The only way back in is to delete everything on this device. If you have a backup, you can restore it afterwards.")
        }
        .sheet(isPresented: $deleting) {
            NavigationStack {
                DeleteAllDataView(startsAtConfirmation: true)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { deleting = false } } }
            }
        }
    }
}

/// Covers the app in the app switcher.
struct PrivacyCover: View {
    var body: some View {
        MirrorMark(size: 84)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Warmth.background.ignoresSafeArea())
    }
}

extension LABiometryType {
    var symbol: String? {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        default: nil
        }
    }
}

/// Puts the lock in its own window above everything, so open sheets and alerts are covered too.
struct AppLockGuard: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var scene: UIWindowScene?
    @State private var window: UIWindow?

    private enum Cover { case none, privacy, lock }
    private var cover: Cover {
        guard model.lock.isEnabled else { return .none }
        if model.lock.isLocked { return .lock }
        return phase == .active ? .none : .privacy
    }

    func body(content: Content) -> some View {
        content
            .background(SceneReader { scene = $0 })
            .onChange(of: phase) { _, now in
                if now == .background { model.lock.didEnterBackground() }
                if now == .active {
                    model.lock.willEnterForeground()
                    Task { await model.lock.unlockWithBiometrics() }
                }
            }
            .onChange(of: cover) { show(cover) }
            .onChange(of: scene) { show(cover) }
            .onChange(of: model.settings.hue) { show(cover) }
    }

    private func show(_ cover: Cover) {
        guard let scene, cover != .none else {
            guard let old = window else { return }
            window = nil
            UIView.animate(withDuration: 0.25) { old.alpha = 0 } completion: { _ in old.isHidden = true }
            return
        }
        scene.windows.forEach { $0.endEditing(true) }
        let root = Group { if cover == .lock { LockScreen() } else { PrivacyCover() } }
            .environment(model)
            .environment(model.settings)
            .tint(Spectrum.color(at: model.settings.hue))
        let window = self.window ?? UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = switch model.settings.brightness {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        self.window = window
    }
}

private struct SceneReader: UIViewRepresentable {
    var onScene: (UIWindowScene?) -> Void

    final class Probe: UIView {
        var onScene: ((UIWindowScene?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            let scene = window?.windowScene
            DispatchQueue.main.async { [onScene] in onScene?(scene) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.onScene = onScene
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {}
}
