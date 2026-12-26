import SwiftUI

enum AppTab: Hashable {
    case chat, journal, speak, library, settings
}

/// Bottom bar: Talk · Journal · Jot · Library · Settings (PRD §4.1).
/// "Jot" is a native tab that opens the voice-capture sheet instead of switching,
/// so the bar stays the system (Liquid Glass) tab bar.
struct MainTabView: View {
    @State private var selection: AppTab = {
        #if DEBUG
        switch DeveloperLaunchOptions.initialTab {
        case "journal": return .journal
        case "library": return .library
        case "settings": return .settings
        default: break
        }
        #endif
        return .chat
    }()
    @State private var showCapture = false

    var body: some View {
        TabView(selection: $selection) {
            Tab("Talk", systemImage: "bubble.left", value: AppTab.chat) {
                ChatView()
            }
            Tab("Journal", systemImage: "book.closed", value: AppTab.journal) {
                JournalView()
            }
            Tab("Jot", systemImage: "mic.badge.plus", value: AppTab.speak) {
                Color.clear
            }
            Tab("Library", systemImage: "square.grid.2x2", value: AppTab.library) {
                LibraryView()
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView()
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .onChange(of: selection) { oldValue, newValue in
            if newValue == .speak {
                selection = oldValue
                showCapture = true
            }
        }
        .sheet(isPresented: $showCapture) {
            CaptureSheet(category: nil)
        }
    }
}
