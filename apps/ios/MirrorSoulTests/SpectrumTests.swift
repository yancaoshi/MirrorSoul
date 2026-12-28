import SwiftUI
import XCTest
@testable import MirrorSoul

final class SpectrumTests: XCTestCase {
    private let white = Spectrum.RGB(r: 1, g: 1, b: 1)
    private let darkBackground = Spectrum.RGB(r: 0, g: 0, b: 0)

    /// Every point of the rainbow stays readable as ink: 4.5 : 1 against white in light mode,
    /// 4.5 : 1 against the dark background in dark mode.
    func testContrastAcrossTheWholeRainbow() {
        for step in 0...100 {
            let position = Double(step) / 100
            let light = Spectrum.rgb(at: position, dark: false)
            let dark = Spectrum.rgb(at: position, dark: true)
            XCTAssertGreaterThanOrEqual(Spectrum.contrast(light, white), 4.5, "light @ \(position)")
            XCTAssertGreaterThanOrEqual(Spectrum.contrast(dark, darkBackground), 4.5, "dark @ \(position)")
        }
    }

    /// Labels on a filled button read at 4.5 : 1 everywhere, in both modes.
    func testFillLabelContrast() {
        for step in 0...100 {
            let position = Double(step) / 100
            for dark in [false, true] {
                let fill = Spectrum.fill(at: position, dark: dark)
                let label = Spectrum.onFill(fill)
                XCTAssertGreaterThanOrEqual(Spectrum.contrast(fill, label), 4.5, "dark=\(dark) @ \(position)")
            }
        }
    }

    /// Red and violet ends take white labels; yellow, green and cyan take black.
    func testLabelColourFollowsTheRainbow() {
        let white = Spectrum.RGB(r: 1, g: 1, b: 1)
        let black = Spectrum.RGB(r: 0, g: 0, b: 0)
        func label(_ position: Double) -> Spectrum.RGB { Spectrum.onFill(Spectrum.fill(at: position, dark: false)) }
        XCTAssertEqual(label(0.0), white, "red")
        XCTAssertEqual(label(0.95), white, "purple")
        XCTAssertEqual(label(1.0), white, "violet end")
        XCTAssertEqual(label(0.72), white, "blue")
        XCTAssertEqual(label(0.1), black, "orange")
        XCTAssertEqual(label(0.184), black, "yellow")
        XCTAssertEqual(label(0.435), black, "green")
        XCTAssertEqual(label(0.636), black, "cyan")
    }

    func testSnapsOnlyNearNamedColours() {
        XCTAssertEqual(Spectrum.snapped(0.44), 0.435)
        XCTAssertEqual(Spectrum.snapped(0.5), 0.5)
        XCTAssertEqual(Spectrum.snapped(-0.2), 0)
        XCTAssertEqual(Spectrum.snapped(1.4), 1)
    }

    func testArcGeometryRoundTrips() {
        let center = CGPoint(x: 100, y: 100)
        for position in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let point = RainbowArc.point(for: position, center: center, radius: 80)
            XCTAssertEqual(RainbowArc.position(for: point, center: center), position, accuracy: 0.001)
        }
        XCTAssertEqual(RainbowArc.position(for: CGPoint(x: 20, y: 150), center: center), 0)
        XCTAssertEqual(RainbowArc.position(for: CGPoint(x: 180, y: 150), center: center), 1)
    }

    // MARK: The palette made from it

    func testEveryPaletteReadsAndKeepsCategoriesApart() {
        for step in 0...100 {
            let palette = Palette(position: Double(step) / 100)
            for ink in [palette.companion, palette.spark] + Palette.hues.map(palette.ink) {
                XCTAssertGreaterThanOrEqual(Spectrum.contrast(ink.light, palette.card.light), 4.5, "@ \(step)")
                XCTAssertGreaterThanOrEqual(Spectrum.contrast(ink.dark, palette.card.dark), 4.5, "@ \(step)")
            }
            // Body text on every coloured surface.
            for surface in [palette.background, palette.soft, palette.mainSoft, palette.companionSoft] {
                XCTAssertGreaterThanOrEqual(Spectrum.contrast(surface.light, .init(r: 0, g: 0, b: 0)), 12)
                XCTAssertGreaterThanOrEqual(Spectrum.contrast(surface.dark, white), 9)
            }
            let hues = [Palette.health, Palette.journal, Palette.ledger, Palette.todo, Palette.notes].map { Palette.lean($0, towards: palette.hue) }
            for (a, b) in zip(hues, hues.dropFirst() + [hues[0] + 360]) { XCTAssertGreaterThanOrEqual(b - a, 24, "@ \(step)") }
        }
    }

    func testOKLCHRoundTrips() {
        for color in [Spectrum.RGB(r: 0.2, g: 0.5, b: 0.8), .init(r: 0.9, g: 0.3, b: 0.2), .init(r: 0.5, g: 0.5, b: 0.5)] {
            let back = OKLCH(color).rgb
            XCTAssertEqual(back.r, color.r, accuracy: 0.01)
            XCTAssertEqual(back.g, color.g, accuracy: 0.01)
            XCTAssertEqual(back.b, color.b, accuracy: 0.01)
        }
    }

    func testInkReadsOnEveryPaper() {
        func rgb(_ color: Color) -> Spectrum.RGB {
            var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            return .init(r: r, g: g, b: b)
        }
        for paper in JournalPaper.allCases {
            XCTAssertGreaterThanOrEqual(Spectrum.contrast(rgb(paper.background), rgb(paper.ink)), 7, paper.rawValue)
            XCTAssertGreaterThanOrEqual(Spectrum.contrast(rgb(paper.background), rgb(paper.secondaryInk)), 4.5, paper.rawValue)
        }
    }
}
