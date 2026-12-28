import SwiftUI

/// The surfaces everything sits on: tinted by the user's colour, never system grey (DesignSystem_Conventions §1.3).
enum Warmth {
    private static var palette: Palette { ThemeStore.shared.palette }

    static var background: Color { palette.background.color }
    /// Cards sitting on the page.
    static var card: Color { palette.card.color }
    /// A quieter fill for chips.
    static var soft: Color { palette.soft.color }
    /// Hairline around cards.
    static var line: Color { palette.line.color }
    /// A pale fill of the user's colour.
    static var mainSoft: Color { palette.mainSoft.color }
    /// The second voice, 60° away: the mirror's bubble, hints.
    static var companion: Color { palette.companion.color }
    static var companionSoft: Color { palette.companionSoft.color }
    /// The opposite colour, for small touches.
    static var spark: Color { palette.spark.color }

    static let radius: CGFloat = 20
    static let smallRadius: CGFloat = 14
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension RecordCategory {
    /// Each category keeps its own colour; all share one lightness and strength, so they look like a set.
    var tint: Color { ThemeStore.shared.palette.ink(hue).color }

    private var hue: Double {
        switch self {
        case .journal: return Palette.journal
        case .ledger: return Palette.ledger
        case .health: return Palette.health
        case .todo: return Palette.todo
        case .notes: return Palette.notes
        }
    }
}

/// A card surface: warm fill, hairline border, soft corners. With a tint, washed with that colour.
struct WarmCard: ViewModifier {
    var padding: CGFloat = 16
    var tint: Color? = nil

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    Warmth.card
                    if let tint { LinearGradient(colors: [tint.opacity(0.17), tint.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing) }
                }
                .clipShape(RoundedRectangle(cornerRadius: Warmth.radius, style: .continuous))
            }
            .overlay(
                RoundedRectangle(cornerRadius: Warmth.radius, style: .continuous)
                    .strokeBorder(tint?.opacity(0.22) ?? Warmth.line, lineWidth: 0.5)
            )
    }
}

extension View {
    func warmCard(padding: CGFloat = 16, tint: Color? = nil) -> some View { modifier(WarmCard(padding: padding, tint: tint)) }

    /// Warm page background that extends under bars.
    /// The main tabs get the colour wash behind their title.
    func warmPage(washed: Bool = false) -> some View {
        scrollContentBackground(.hidden)
            .background { if washed { PageBackground() } else { Warmth.background.ignoresSafeArea() } }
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
