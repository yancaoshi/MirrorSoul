import SwiftUI

/// Theme colour (PRD D1): a continuous rainbow arc. Drag anywhere on it;
/// the knob settles gently on the named colours.
struct ThemePickerView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        VStack(spacing: 28) {
            ThemePreview()
                .padding(.top, 12)
                .animation(.smooth(duration: 0.2), value: settings.hue)
            Spacer(minLength: 0)
            RainbowArc(position: $settings.hue)
                .padding(.horizontal, 24)
            Text(Spectrum.nearestStop(to: settings.hue).name)
                .font(.headline)
                .foregroundStyle(.tint)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.15), value: Spectrum.nearestStop(to: settings.hue).position)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
        .background(Warmth.background.ignoresSafeArea())
        .navigationTitle(Text("Theme"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A small sample of what the colour touches: a sent bubble, a button, an icon.
private struct ThemePreview: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "book.closed")
                    .foregroundStyle(.tint)
                Text("Journal")
                    .foregroundStyle(.primary)
                Spacer()
                // What the colour brings with it.
                ForEach(RecordCategory.allCases) { category in
                    Image(systemName: category.symbol).font(.footnote).foregroundStyle(category.tint)
                }
            }
            Text("How was your day?")
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Warmth.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("I'm here. Say anything.")
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Warmth.mainSoft, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Button {} label: {
                Text("Save").frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .allowsHitTesting(false)
        }
        .warmCard()
        .accessibilityHidden(true)
    }
}

/// Upper half of a ring filled with the rainbow, with a draggable knob.
struct RainbowArc: View {
    @Binding var position: Double

    private let lineWidth: CGFloat = 30
    private let knobSize: CGFloat = 38

    var body: some View {
        GeometryReader { geo in
            let inset = lineWidth / 2 + 2
            let radius = max(min(geo.size.width / 2, geo.size.height) - inset, 10)
            let center = CGPoint(x: geo.size.width / 2, y: radius + inset)
            ZStack {
                Circle()
                    .trim(from: 0.5, to: 1)
                    .stroke(
                        AngularGradient(colors: Spectrum.gradient(), center: .center,
                                        startAngle: .degrees(180), endAngle: .degrees(360)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .frame(width: radius * 2, height: radius * 2)
                    .position(center)
                Circle()
                    .fill(Spectrum.fillColor(at: position))
                    .frame(width: knobSize, height: knobSize)
                    .overlay(Circle().stroke(.white, lineWidth: 4))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    .position(Self.point(for: position, center: center, radius: radius))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        position = Spectrum.snapped(Self.position(for: value.location, center: center))
                    }
            )
        }
        .aspectRatio(2, contentMode: .fit)
        .padding(.bottom, knobSize / 2)
        .sensoryFeedback(.selection, trigger: Spectrum.nearestStop(to: position).position) { _, _ in
            Spectrum.stops.contains { $0.position == position }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Theme"))
        .accessibilityValue(Text(Spectrum.nearestStop(to: position).name))
        .accessibilityAdjustableAction { direction in
            let index = Spectrum.stops.firstIndex { $0.position == Spectrum.nearestStop(to: position).position } ?? 3
            switch direction {
            case .increment: position = Spectrum.stops[min(index + 1, Spectrum.stops.count - 1)].position
            case .decrement: position = Spectrum.stops[max(index - 1, 0)].position
            @unknown default: break
            }
        }
    }

    /// 0 = left end (red), 1 = right end (violet), over the top.
    static func point(for position: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = Double.pi * (1 + position)
        return CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
    }

    static func position(for location: CGPoint, center: CGPoint) -> Double {
        let dx = Double(location.x - center.x)
        let dy = Double(location.y - center.y)
        if dy >= 0 { return dx < 0 ? 0 : 1 }
        let angle = atan2(dy, dx) // -π … 0 across the upper half
        return min(max((angle + .pi) / .pi, 0), 1)
    }
}
