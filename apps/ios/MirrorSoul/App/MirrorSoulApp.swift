import SwiftUI
import UserNotifications

@main
struct MirrorSoulApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = ForegroundNotifications.shared
    }

    @State private var model: AppModel? = {
        #if DEBUG
        if let model = DeveloperLaunchOptions.isolatedModel() { return model }
        #endif
        if let database = try? AppDatabase.openDefault() {
            let model = AppModel(database: database)
            #if DEBUG
            DeveloperLaunchOptions.apply(to: model)
            #endif
            return model
        }
        return nil
    }()

    var body: some Scene {
        WindowGroup {
            if let model {
                RootView()
                    .modifier(AppLockGuard())
                    .environment(model)
                    .environment(model.settings)
                    .tint(Spectrum.color(at: model.settings.hue))
                    .preferredColorScheme(model.settings.brightness.colorScheme)
            } else {
                // The database could not be opened (disk full, corrupted file). Nothing is deleted.
                ContentUnavailableView("Storage unavailable", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text("MirrorSoul couldn't open its data on this device. Free up space and restart the app."))
            }
        }
    }
}

/// First run (Welcome → Model) or the main tab bar.
struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if settings.onboardingDone {
                MainTabView()
            } else {
                FirstRunView()
            }
        }
        // Any change to the records or to the lock that hides their words, and each return to the app, which
        // sets the next ones of those that can't repeat by themselves.
        .task(id: "\(model.revision) \(model.lock.isEnabled) \(scenePhase == .active)") {
            if scenePhase == .active { model.clearOldChat() }
            await model.syncReminders()
        }
    }
}
