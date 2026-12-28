import Observation
import SwiftUI

/// Lightness, chroma and hue as the eye sees them (OKLCH): equal steps look equal, so colours made with the same
/// lightness and chroma belong together whatever their hue.
struct OKLCH: Equatable {
    var l: Double
    var c: Double
    /// Degrees.
    var h: Double

    init(l: Double, c: Double, h: Double) { (self.l, self.c, self.h) = (l, c, h) }

    init(_ rgb: Spectrum.RGB) {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (linear(rgb.r), linear(rgb.g), linear(rgb.b))
        let x = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let y = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let z = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * x - 2.4285922050 * y + 0.4505937099 * z
        let bb = 0.0259040371 * x + 0.7827717662 * y - 0.8086757660 * z
        l = 0.2104542553 * x + 0.7936177850 * y - 0.0040720468 * z
        c = hypot(a, bb)
        h = atan2(bb, a) * 180 / .pi
    }

    /// The nearest colour a screen can show: only the chroma gives way.
    var rgb: Spectrum.RGB {
        var chroma = c
        while true {
            let (a, b) = (chroma * cos(h * .pi / 180), chroma * sin(h * .pi / 180))
            let x = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
            let y = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
            let z = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
            let values = [4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z,
                          -1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z,
                          -0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z]
            if chroma <= 0 || values.allSatisfy({ $0 > -0.0005 && $0 < 1.0005 }) {
                let v = values.map { value -> Double in
                    let clipped = min(max(value, 0), 1)
                    return clipped <= 0.0031308 ? 12.92 * clipped : 1.055 * pow(clipped, 1 / 2.4) - 0.055
                }
                return .init(r: v[0], g: v[1], b: v[2])
            }
            chroma -= 0.004
        }
    }
}

/// Every colour of the app, calculated from the one the user picked (DesignSystem_Conventions §1.3).
///
/// - **Surfaces**: the user's hue with almost no chroma, so the whole room takes on a little of it.
/// - **Companion**: 60° further round the wheel. Close enough to be family, far enough to be a second voice.
/// - **Spark**: the opposite side (180°), for small touches only.
/// - **Categories**: fixed hues, so Health stays Health, each leaning up to 10° towards the user's.
struct Palette: Equatable {
    /// One role, by day and by night.
    struct Pair: Equatable {
        var light: Spectrum.RGB
        var dark: Spectrum.RGB
        var color: Color { Color(light: Color(rgb: light), dark: Color(rgb: dark)) }
    }

    let hue: Double
    let background, card, soft, line: Pair
    let mainSoft, companion, companionSoft, spark: Pair
    private let inks: [Double: Pair]

    init(position: Double) {
        let hue = OKLCH(Spectrum.rgb(at: position, dark: false)).h
        self.hue = hue
        func surface(_ l: Double, _ c: Double, _ dl: Double, _ dc: Double, _ h: Double = hue) -> Pair {
            Pair(light: OKLCH(l: l, c: c, h: h).rgb, dark: OKLCH(l: dl, c: dc, h: h).rgb)
        }
        background = surface(0.972, 0.012, 0.19, 0.012)
        let card = surface(0.993, 0.004, 0.245, 0.015)
        self.card = card
        soft = surface(0.942, 0.024, 0.295, 0.022)
        line = surface(0.900, 0.024, 0.36, 0.024)
        mainSoft = surface(0.915, 0.060, 0.34, 0.065)
        companionSoft = surface(0.940, 0.042, 0.31, 0.050, hue + 60)
        func ink(_ h: Double) -> Pair { Self.ink(h, on: card) }
        companion = ink(hue + 60)
        spark = ink(hue + 180)
        inks = Dictionary(uniqueKeysWithValues: Self.hues.map { ($0, ink(Self.lean($0, towards: hue))) })
    }

    // Base hues: at least 40° apart, so that they stay apart after leaning.
    static let health = 0.0, journal = 48.0, ledger = 94.0, todo = 180.0, notes = 255.0
    /// What a user can pick for a category of their own.
    static let shelves = [255.0, 0.0, 295.0, 135.0, 94.0, 180.0, 48.0, 325.0]
    static let hues = Set([health, journal, ledger, todo, notes] + shelves)

    func ink(_ base: Double) -> Pair { inks[base] ?? companion }

    /// Half the way towards the user's hue, 10° at most.
    static func lean(_ hue: Double, towards target: Double) -> Double {
        let way = (target - hue).remainder(dividingBy: 360)
        return hue + min(max(way / 2, -10), 10)
    }

    /// A colour for icons and small text: as light (or dark) as it can be while reading at 4.5 : 1 on a card.
    private static func ink(_ hue: Double, on card: Pair) -> Pair {
        var light = OKLCH(l: 0.60, c: 0.135, h: hue)
        while Spectrum.contrast(light.rgb, card.light) < 4.6 { light.l -= 0.01 }
        var dark = OKLCH(l: 0.78, c: 0.105, h: hue)
        while Spectrum.contrast(dark.rgb, card.dark) < 4.6 { dark.l += 0.01 }
        return Pair(light: light.rgb, dark: dark.rgb)
    }
}

/// The palette in use. Reading a colour in a view's body is enough to be redrawn when the user picks another.
@Observable
final class ThemeStore: @unchecked Sendable {
    static let shared = ThemeStore()
    private(set) var palette = Palette(position: Spectrum.defaultPosition)
    @ObservationIgnored private var position = Spectrum.defaultPosition

    func use(_ position: Double) {
        guard position != self.position else { return }
        self.position = position
        palette = Palette(position: position)
    }
}

/// The page behind the main tabs: the user's colour and its companion, fading out below the title.
struct PageBackground: View {
    var body: some View {
        ZStack(alignment: .top) {
            Warmth.background
            LinearGradient(colors: [Warmth.mainSoft, Warmth.companionSoft], startPoint: .leading, endPoint: .trailing)
                .frame(height: 330)
                .mask(LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
        }
        .ignoresSafeArea()
    }
}
