import SwiftUI

/// The paper journal entries are read and written on (PRD D11). Only the sheet and the ink change.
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

    /// The colour is the texture's own average, shown until it is loaded.
    private var values: (background: UInt32, ink: UInt32, secondary: UInt32, texture: String) {
        switch self {
        case .auto, .cream: (0xF8EEDE, 0x2B2620, 0x665A4B, "PaperCream")
        case .rice: (0xE9E3D9, 0x1E1B18, 0x5A5148, "PaperRice")
        case .recycled: (0xDEDFD2, 0x20231E, 0x4F554A, "PaperRecycled")
        case .kraft: (0xCEAF87, 0x2C1D13, 0x4A3421, "PaperKraft")
        case .midnight: (0x1E2638, 0xEDE6D6, 0xB4AB9A, "PaperMidnight")
        }
    }

    var background: Color { Color(hex: values.background) }
    var ink: Color { Color(hex: values.ink) }
    var secondaryInk: Color { Color(hex: values.secondary) }
    var scheme: ColorScheme { self == .midnight ? .dark : .light }

    /// A scan-like texture that repeats without seams (DesignSystem_Conventions §1.2).
    var texture: Image { Image(values.texture) }
}

/// The sheet itself, edge to edge.
struct PaperBackground: View {
    var paper: JournalPaper

    var body: some View {
        ZStack {
            paper.background
            paper.texture.resizable(resizingMode: .tile)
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
                            shown.texture.resizable(resizingMode: .tile)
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
