import SwiftUI

/// The mirror mark used on Welcome, empty states and the lock screen: a soft glow with a
/// quiet ring, in the theme colour.
struct MirrorMark: View {
    var size: CGFloat = 72

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color.accentColor.opacity(0.28), Color.accentColor.opacity(0.06)],
                                     center: .center, startRadius: 0, endRadius: size * 0.6))
            Circle()
                .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5)
            Image(systemName: "sparkle")
                .font(.system(size: size * 0.36, weight: .light))
                .foregroundStyle(.tint)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The mark, slowly breathing. Still when Reduce Motion is on.
struct BreathingMark: View {
    var size: CGFloat = 96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inhale = false

    var body: some View {
        MirrorMark(size: size)
            .scaleEffect(inhale ? 1.06 : 0.96)
            .opacity(inhale ? 1 : 0.85)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) { inhale = true }
            }
    }
}

/// Neutral empty state: mark + one line, no instructions (UI_SPEC §5).
struct EmptyStateView: View {
    var text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 16) {
            MirrorMark()
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// Never lose words quietly: say so, and leave them where they are.
    func saveFailedAlert(_ isPresented: Binding<Bool>) -> some View {
        alert(Text("Not saved"), isPresented: isPresented) { Button("OK") {} } message: {
            Text("Your words are still here. Check free space and try again.")
        }
    }
}

extension Date {
    /// "Today", "Yesterday" or a medium date, for section headers.
    var dayHeader: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return String(localized: "Today") }
        if calendar.isDateInYesterday(self) { return String(localized: "Yesterday") }
        return formatted(date: .abbreviated, time: .omitted)
    }
}
