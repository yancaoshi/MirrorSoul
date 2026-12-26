import SwiftUI
import UIKit

/// The paper journal entries are read and written on (PRD D11). Only colour, grain and ink change.
enum JournalPaper: String, CaseIterable, Identifiable, Sendable {
    case auto, cream, rice, recycled, kraft, midnight

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .auto: "Automatic"
        case .cream: "Cream"
        case .rice: "Rice"
        case .recycled: "Recycled"
        case .kraft: "Kraft"
        case .midnight: "Midnight"
        }
    }

    /// Automatic = Cream by day, Midnight by night.
    func resolved(dark: Bool) -> JournalPaper { self == .auto ? (dark ? .midnight : .cream) : self }

    private var values: (background: UInt32, ink: UInt32, secondary: UInt32, fibres: Int, fibreLength: CGFloat, strength: CGFloat) {
        switch self {
        case .auto, .cream: (0xFBF6EA, 0x2B2620, 0x6E6354, 1400, 1.5, 0.05)
        case .rice: (0xF4EFE4, 0x1E1B18, 0x655B51, 900, 14, 0.09)
        case .recycled: (0xE9E7E2, 0x22211F, 0x5B5953, 2600, 1.8, 0.16)
        case .kraft: (0xD9C3A0, 0x33241A, 0x5E4630, 2200, 6, 0.18)
        case .midnight: (0x171C29, 0xEDE6D6, 0xAAA190, 900, 1.2, 0.06)
        }
    }

    var background: Color { Color(hex: values.background) }
    var ink: Color { Color(hex: values.ink) }
    var secondaryInk: Color { Color(hex: values.secondary) }
    var scheme: ColorScheme { self == .midnight ? .dark : .light }

    /// Grain generated once per paper and tiled; the same every time, no bundled images.
    @MainActor private static var tiles: [JournalPaper: UIImage] = [:]

    @MainActor var grain: UIImage {
        if let tile = Self.tiles[self] { return tile }
        let side: CGFloat = 220
        var seed: UInt64 = 0x9E37_79B9
        func next() -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
        }
        let (_, _, _, fibres, length, strength) = values
        let light = self == .midnight
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            for _ in 0..<fibres {
                let x = next() * side, y = next() * side
                let width = 0.6 + next() * length
                UIColor(white: light ? 1 : 0.15, alpha: strength * (0.4 + next())).setFill()
                context.fill(CGRect(x: x, y: y, width: width, height: 0.6 + next() * 0.7))
            }
        }
        Self.tiles[self] = image
        return image
    }
}

/// The sheet itself, edge to edge.
struct PaperBackground: View {
    var paper: JournalPaper

    var body: some View {
        ZStack {
            paper.background
            Image(uiImage: paper.grain).resizable(resizingMode: .tile)
        }
        .ignoresSafeArea()
    }
}

/// Paper swatches: used in Settings and while reading or writing.
struct PaperPicker: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 14)], spacing: 16) {
            ForEach(JournalPaper.allCases) { paper in
                let shown = paper.resolved(dark: scheme == .dark)
                Button {
                    settings.paper = paper
                } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            shown.background
                            Image(uiImage: shown.grain).resizable(resizingMode: .tile)
                            Text(verbatim: "Aa").font(.system(.title3, design: .serif)).foregroundStyle(shown.ink)
                        }
                        .frame(height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(settings.paper == paper ? AnyShapeStyle(.tint) : AnyShapeStyle(Warmth.line),
                                          lineWidth: settings.paper == paper ? 3 : 1))
                        Text(paper.title).font(.caption).foregroundStyle(Color.primary)
                    }
                }
                .buttonStyle(.pressableCard)
                .accessibilityAddTraits(settings.paper == paper ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: settings.paper)
    }
}

/// Settings → Paper.
struct PaperSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let paper = settings.paper.resolved(dark: scheme == .dark)
        ScrollView {
            VStack(spacing: 20) {
                Text("Your journal entries look like this.")
                    .font(.system(.body, design: .serif))
                    .lineSpacing(10)
                    .foregroundStyle(paper.ink)
                    .frame(maxWidth: .infinity, minHeight: 140)
                    .background(PaperBackground(paper: paper))
                    .clipShape(RoundedRectangle(cornerRadius: Warmth.radius, style: .continuous))
                    .animation(.smooth, value: settings.paper)
                PaperPicker()
            }
            .padding(20)
        }
        .background(Warmth.background.ignoresSafeArea())
        .navigationTitle(Text("Paper"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
