import SwiftUI

/// The warm, quiet layer on top of the spectrum tint (DesignSystem_Conventions §5).
/// Surfaces are tinted paper, not system grey; corners are soft; nothing shouts.
enum Warmth {
    /// Page background: warm cream by day, warm charcoal by night.
    static let background = Color(light: Color(hex: 0xFAF6EF), dark: Color(hex: 0x181512))
    /// Cards sitting on the page.
    static let card = Color(light: Color(hex: 0xFFFDF9), dark: Color(hex: 0x24201C))
    /// A quieter fill for chips and the mirror's own bubbles.
    static let soft = Color(light: Color(hex: 0xF1EADF), dark: Color(hex: 0x2E2924))
    /// Hairline around cards.
    static let line = Color(light: Color(hex: 0xE9E0D2), dark: Color(hex: 0x3A342D))

    static let radius: CGFloat = 20
    static let smallRadius: CGFloat = 14
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension RecordCategory {
    /// A soft, muted colour per category so lists read at a glance without a rainbow of chrome.
    var tint: Color {
        switch self {
        case .journal: return Color(light: Color(hex: 0xB86A4B), dark: Color(hex: 0xE0A084))
        case .ledger: return Color(light: Color(hex: 0x9A7A2C), dark: Color(hex: 0xDDBE6A))
        case .mood: return Color(light: Color(hex: 0xB85F7E), dark: Color(hex: 0xE59BB6))
        case .books: return Color(light: Color(hex: 0x4F7399), dark: Color(hex: 0x8FB4D8))
        case .sleep: return Color(light: Color(hex: 0x6366A8), dark: Color(hex: 0xA3A7E6))
        case .health: return Color(light: Color(hex: 0xB5524D), dark: Color(hex: 0xE69A94))
        case .people: return Color(light: Color(hex: 0x6B8247), dark: Color(hex: 0xA9C27F))
        case .ideas: return Color(light: Color(hex: 0xB07A1E), dark: Color(hex: 0xE8BB62))
        case .reminders: return Color(light: Color(hex: 0x2F7F78), dark: Color(hex: 0x7FC4BC))
        }
    }
}

/// A card surface: warm fill, hairline border, soft corners.
struct WarmCard: ViewModifier {
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Warmth.card, in: RoundedRectangle(cornerRadius: Warmth.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Warmth.radius, style: .continuous)
                    .strokeBorder(Warmth.line, lineWidth: 0.5)
            )
    }
}

extension View {
    func warmCard(padding: CGFloat = 16) -> some View { modifier(WarmCard(padding: padding)) }

    /// Warm page background that extends under bars.
    func warmPage() -> some View {
        scrollContentBackground(.hidden)
            .background(Warmth.background.ignoresSafeArea())
    }
}

extension Date {
    /// A greeting by the hour, written the way a friend would say it. No exclamation marks.
    static var greetingKey: LocalizedStringKey {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: return "Good morning."
        case 11..<14: return "Good afternoon."
        case 14..<18: return "Good afternoon."
        case 18..<23: return "Good evening."
        default: return "Still up?" // the line below already says "I'm here."
        }
    }
}

// MARK: - Buttons & touch feedback

/// The primary button: the vivid theme fill with a label that reads on it (white at the rainbow's
/// ends, black through yellow, green and cyan). Presses sink slightly and tap softly.
struct ProminentButtonStyle: ButtonStyle {
    var circle = false

    @Environment(AppSettings.self) private var settings
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = Spectrum.fillColor(at: settings.hue)
        let label = configuration.label
            .font(.headline)
            .foregroundStyle(Spectrum.onFillColor(at: settings.hue))
        Group {
            if circle {
                label.background(fill, in: Circle())
            } else {
                label
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(fill, in: Capsule())
            }
        }
        .opacity(isEnabled ? 1 : 0.35)
        .scaleEffect(configuration.isPressed ? 0.96 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
        .animation(.easeOut(duration: 0.2), value: isEnabled)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
    static var prominentCircle: ProminentButtonStyle { ProminentButtonStyle(circle: true) }
}

/// Cards that can be tapped sink a little under the finger, like a page being pressed.
struct PressableCardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableCardStyle {
    static var pressableCard: PressableCardStyle { PressableCardStyle() }
}
