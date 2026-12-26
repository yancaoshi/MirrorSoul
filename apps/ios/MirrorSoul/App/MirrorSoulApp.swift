import SwiftUI

@main
struct MirrorSoulApp: App {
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

    var body: some View {
        if settings.onboardingDone {
            MainTabView()
        } else {
            FirstRunView()
        }
    }
}
