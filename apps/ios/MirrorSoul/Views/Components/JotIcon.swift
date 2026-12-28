import SwiftUI

/// A voice with a sparkle: speak, and it is understood. Drawn from system symbols, since none says both.
enum JotIcon {
    /// From the user's colour to its companion.
    static func image(at position: Double, dark: Bool) -> Image {
        let companion = Palette(position: position).companion
        let colors = [Spectrum.rgb(at: position, dark: dark), dark ? companion.dark : companion.light]
            .map { CGColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: 1) }
        let voice = UIImage(systemName: "waveform", withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .semibold))!
        let sparkle = UIImage(systemName: "sparkle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))!
        let size = CGSize(width: voice.size.width + 7, height: voice.size.height + 5)
        let drawn = UIGraphicsImageRenderer(size: size).image { context in
            voice.draw(at: CGPoint(x: 0, y: 5))
            let spot = CGRect(x: size.width - sparkle.size.width, y: 0, width: sparkle.size.width, height: sparkle.size.height)
            // A little air between the two.
            context.cgContext.setBlendMode(.clear)
            context.cgContext.fillEllipse(in: spot.insetBy(dx: -1, dy: -1))
            context.cgContext.setBlendMode(.normal)
            sparkle.draw(in: spot)
            context.cgContext.setBlendMode(.sourceIn)
            let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
            context.cgContext.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: [])
        }
        return Image(uiImage: drawn.withRenderingMode(.alwaysOriginal))
    }
}

/// Shown once above the Jot button, which has no room for a label, until it is tapped or closed.
struct JotHint: View {
    var close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Just say it").font(.headline)
                Text("“Lunch 35”, “wake me at 7”, “loved that film”. It goes where it belongs.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .padding(.top, -12)
            .padding(.trailing, -12)
            .accessibilityLabel(Text("Close"))
        }
        .foregroundStyle(Warmth.card)
        .padding(16)
        .frame(maxWidth: 290, alignment: .leading)
        .background(Warmth.companion, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            Triangle().fill(Warmth.companion).frame(width: 20, height: 10).offset(x: -18, y: 9)
        }
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}
