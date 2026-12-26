import SwiftUI

/// The theme colour is a point on a continuous rainbow (DesignSystem_Conventions §1).
/// `position` runs 0 (red) … 1 (violet). Brand layer: same on every platform.
enum Spectrum {
    /// Violet end of the rainbow, as an HSB hue (≈ 300°). We stop before magenta wraps back to red.
    static let maxHue = 0.83
    static let defaultPosition = 0.435

    /// Named points on the rainbow: the knob snaps to them gently and VoiceOver reads their names.
    struct Stop: Identifiable {
        let position: Double
        let name: LocalizedStringResource
        var id: Double { position }
    }

    static let stops: [Stop] = [
        Stop(position: 0.0, name: "Red"),
        Stop(position: 0.1, name: "Orange"),
        Stop(position: 0.184, name: "Yellow"),
        Stop(position: 0.435, name: "Green"),
        Stop(position: 0.636, name: "Cyan"),
        Stop(position: 0.72, name: "Blue"),
        Stop(position: 0.95, name: "Purple")
    ]

    static let snapDistance = 0.018

    static func nearestStop(to position: Double) -> Stop {
        stops.min { abs($0.position - position) < abs($1.position - position) } ?? stops[3]
    }

    /// Pulls `position` onto a named stop when it is very close to one.
    static func snapped(_ position: Double) -> Double {
        let clamped = min(max(position, 0), 1)
        let stop = nearestStop(to: clamped)
        return abs(stop.position - clamped) <= snapDistance ? stop.position : clamped
    }

    /// The tint for a rainbow position, adjusted per appearance.
    static func color(at position: Double) -> Color {
        Color(light: Color(rgb: rgb(at: position, dark: false)), dark: Color(rgb: rgb(at: position, dark: true)))
    }

    /// Colours along the arc, for the gradient.
    static func gradient(samples: Int = 24) -> [Color] {
        (0...samples).map { color(at: Double($0) / Double(samples)) }
    }

    // MARK: Pure colour math (unit-tested)

    struct RGB: Equatable {
        var r: Double
        var g: Double
        var b: Double
    }

    /// The theme has two roles.
    ///
    /// - **Ink** (`rgb`): the colour as a foreground on the page: links, icons, small labels.
    ///   Light mode darkens it until it reaches 4.5 : 1 on white; dark mode keeps it bright (4.5 : 1 on black).
    /// - **Fill** (`fill`): the colour as a surface: buttons, the selected day, the knob. It stays lighter than the ink,
    ///   and its label is white at the red and violet ends but black through orange, yellow, green and
    ///   cyan, whichever reads better (`onFill`, always ≥ 4.5 : 1).
    static func rgb(at position: Double, dark: Bool) -> RGB {
        let hue = min(max(position, 0), 1) * maxHue
        if dark {
            // Lighten (less saturation) until it reads on the dark background at 4.5 : 1.
            var saturation = 0.72
            var color = hsb(hue: hue, saturation: saturation, brightness: 1.0)
            while contrast(color, RGB(r: 0, g: 0, b: 0)) < 4.5 && saturation > 0.2 {
                saturation -= 0.01
                color = hsb(hue: hue, saturation: saturation, brightness: 1.0)
            }
            return color
        }
        var brightness = 0.95
        var color = hsb(hue: hue, saturation: 0.88, brightness: brightness)
        while contrast(color, RGB(r: 1, g: 1, b: 1)) < 4.5 && brightness > 0.3 {
            brightness -= 0.01
            color = hsb(hue: hue, saturation: 0.88, brightness: brightness)
        }
        return color
    }

    /// The surface colour. Orange … cyan are softened, because at full strength they glow like a
    /// highlighter; the black label has contrast to spare. The ends deepen until white reads on them.
    static func fill(at position: Double, dark: Bool) -> RGB {
        let hue = min(max(position, 0), 1) * maxHue
        let white = RGB(r: 1, g: 1, b: 1)
        let vivid = hsb(hue: hue, saturation: 0.86, brightness: 0.96)
        guard contrast(vivid, white) >= whiteLabelThreshold else {
            return hsb(hue: hue, saturation: dark ? 0.52 : 0.58, brightness: dark ? 0.82 : 0.86)
        }
        // Dark mode's ink is already light enough to sit on a dark page with a black label.
        if dark { return rgb(at: position, dark: true) }
        var brightness = 0.92
        var color = hsb(hue: hue, saturation: 0.76, brightness: brightness)
        while contrast(color, white) < 4.5 && brightness > 0.3 {
            brightness -= 0.01
            color = hsb(hue: hue, saturation: 0.76, brightness: brightness)
        }
        return color
    }

    /// Below this contrast against white a colour is considered "light" and gets a black label.
    static let whiteLabelThreshold = 3.0

    /// Label colour for a fill: white whenever white reads at 4.5 : 1 (the red and violet ends,
    /// after `fill` deepens them), otherwise black. Black on the light colours is always above 4.5 : 1.
    static func onFill(_ fill: RGB) -> RGB {
        contrast(fill, RGB(r: 1, g: 1, b: 1)) >= 4.5 ? RGB(r: 1, g: 1, b: 1) : RGB(r: 0, g: 0, b: 0)
    }

    static func fillColor(at position: Double) -> Color {
        Color(light: Color(rgb: fill(at: position, dark: false)), dark: Color(rgb: fill(at: position, dark: true)))
    }

    static func onFillColor(at position: Double) -> Color {
        Color(light: Color(rgb: onFill(fill(at: position, dark: false))), dark: Color(rgb: onFill(fill(at: position, dark: true))))
    }

    static func hsb(hue: Double, saturation: Double, brightness: Double) -> RGB {
        let h = (hue - floor(hue)) * 6
        let sector = Int(h) % 6
        let f = h - floor(h)
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - saturation * f)
        let t = brightness * (1 - saturation * (1 - f))
        switch sector {
        case 0: return RGB(r: brightness, g: t, b: p)
        case 1: return RGB(r: q, g: brightness, b: p)
        case 2: return RGB(r: p, g: brightness, b: t)
        case 3: return RGB(r: p, g: q, b: brightness)
        case 4: return RGB(r: t, g: p, b: brightness)
        default: return RGB(r: brightness, g: p, b: q)
        }
    }

    static func luminance(_ color: RGB) -> Double {
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b)
    }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let la = luminance(a)
        let lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

enum Brightness: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

extension Color {
    /// A color that differs between light and dark appearance.
    init(light: Color, dark: Color) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }

    init(rgb: Spectrum.RGB) {
        self.init(red: rgb.r, green: rgb.g, blue: rgb.b)
    }
}
