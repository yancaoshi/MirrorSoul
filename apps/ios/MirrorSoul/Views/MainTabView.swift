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
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AppConfig.Keys.jotHinted) private var jotHinted = false

    /// Tests with throwaway data don't want something new lying over the screen.
    private static var showsHints: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("-ms-isolated") || arguments.contains("-ms-jot-hint")
        #else
        return true
        #endif
    }

    /// Jot is the main way in, so the system draws it as the prominent tab where it can.
    private static var jotRole: TabRole? {
        if #available(iOS 27.0, *) { .prominent } else { nil }
    }

    var body: some View {
        TabView(selection: $selection) {
            Tab("Talk", systemImage: "bubble.left", value: AppTab.chat) {
                ChatView()
            }
            Tab("Journal", systemImage: "book.closed", value: AppTab.journal) {
                JournalView()
            }
            Tab(value: AppTab.speak, role: Self.jotRole) {
                Color.clear
            } label: {
                Label { Text("Jot") } icon: { JotIcon.image(at: settings.hue, dark: scheme == .dark) }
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
                jotHinted = true
            }
        }
        .overlay(alignment: .bottomTrailing) {
            // Only where the button stands alone at the end, without a label.
            if #available(iOS 27.0, *), !jotHinted, Self.showsHints {
                JotHint { withAnimation(.smooth) { jotHinted = true } }
                    .padding(.trailing, 20)
                    .padding(.bottom, 70)
                    .transition(.scale(scale: 0.8, anchor: .bottomTrailing).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showCapture) {
            CaptureSheet(category: nil)
        }
    }
}
