import SwiftUI

/// Six dots and a number pad. Calls `onComplete` with each full PIN; return false to shake and clear.
struct PINPad: View {
    var biometrySymbol: String?
    var disabled = false
    var onBiometry: () -> Void = {}
    var onComplete: (String) async -> Bool

    @State private var digits = ""
    @State private var shakes = 0
    @State private var checking = false
    @ScaledMetric(relativeTo: .title) private var keySize: CGFloat = 72

    private var key: CGFloat { min(keySize, 88) }

    var body: some View {
        VStack(spacing: 32) {
            HStack(spacing: 16) {
                ForEach(0..<AppLock.pinLength, id: \.self) { index in
                    Circle()
                        .fill(index < digits.count ? AnyShapeStyle(.tint) : AnyShapeStyle(Warmth.line))
                        .frame(width: 14, height: 14)
                        .scaleEffect(index < digits.count ? 1 : 0.8)
                }
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: digits.count)
            .modifier(Shake(animatableData: CGFloat(shakes)))
            .accessibilityElement()
            .accessibilityLabel(Text("\(digits.count) of \(AppLock.pinLength) digits"))

            Grid(horizontalSpacing: 22, verticalSpacing: 14) {
                ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                    GridRow { ForEach(row, id: \.self) { number($0) } }
                }
                GridRow {
                    if let biometrySymbol {
                        icon(biometrySymbol, label: "Unlock", action: onBiometry)
                    } else {
                        Color.clear.frame(width: key, height: key)
                    }
                    number(0)
                    icon("delete.left", label: "Delete") { if !digits.isEmpty { digits.removeLast() } }
                        .opacity(digits.isEmpty ? 0 : 1)
                        .animation(.smooth(duration: 0.2), value: digits.isEmpty)
                }
            }
            .disabled(disabled || checking)
            .opacity(disabled ? 0.4 : 1)
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: digits.count) { old, new in new > old }
        .sensoryFeedback(.error, trigger: shakes)
    }

    private func number(_ value: Int) -> some View {
        Button {
            guard digits.count < AppLock.pinLength else { return }
            digits.append(String(value))
            if digits.count == AppLock.pinLength { submit() }
        } label: {
            Text(value, format: .number)
                .font(.system(.title, design: .rounded))
                .foregroundStyle(Color.primary)
                .frame(width: key, height: key)
                .background(Warmth.card, in: Circle())
                .overlay(Circle().strokeBorder(Warmth.line, lineWidth: 0.5))
        }
        .buttonStyle(.pressableCard)
    }

    private func icon(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title2).frame(width: key, height: key).contentShape(Circle())
        }
        .buttonStyle(.pressableCard)
        .accessibilityLabel(Text(label))
    }

    private func submit() {
        let pin = digits
        checking = true
        Task {
            let accepted = await onComplete(pin)
            if !accepted { withAnimation(.linear(duration: 0.35)) { shakes += 1 } }
            digits = ""
            checking = false
        }
    }
}

private struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 6), y: 0))
    }
}
