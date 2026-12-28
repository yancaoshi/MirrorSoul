import SwiftUI

/// First run (PRD A1): a four-page guide, then straight to Talk. Only a build with no model to talk to
/// (the open-source one, before a key) adds the "Connect a model" step.
struct FirstRunView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var path: [Step] = []

    enum Step: Hashable { case model }

    var body: some View {
        NavigationStack(path: $path) {
            GuideView {
                if model.canTalk { settings.onboardingDone = true } else { path.append(.model) }
            }
            .navigationDestination(for: Step.self) { _ in
                ModelSettingsView(mode: .firstRun) {
                    settings.onboardingDone = true
                }
            }
        }
    }
}

/// What the app does, one page per area: what you can do there and where to find it.
enum GuidePage: Int, CaseIterable, Identifiable {
    case talk, jot, journal, data

    var id: Int { rawValue }

    /// The tab this page is about, so the reader knows where to tap.
    var tab: (symbol: String, name: LocalizedStringKey) {
        switch self {
        case .talk: ("bubble.left", "Talk")
        case .jot: ("waveform", "Jot")
        case .journal: ("book.closed", "Journal")
        case .data: ("gearshape", "Settings")
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .talk: "Talk with your mirror"
        case .jot: "Jot by voice"
        case .journal: "Journal and library"
        case .data: "Your data"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .talk: "A friend to turn to when you don't know who to tell."
        case .jot: "Tap the voice button, say what happened, then send it."
        case .journal: "Look back at what you recorded."
        case .data: "Records are stored on this phone."
        }
    }

    var features: [GuideFeature] {
        switch self {
        case .talk: [
            .init(symbol: "text.bubble", name: "Chat", detail: "Type what's on your mind and the mirror answers."),
            .init(symbol: "slider.horizontal.3", name: "Three voices", detail: "Gentle, Honest or Challenge, in Settings → Mirror."),
            .init(symbol: "hand.thumbsup", name: "Rate a reply", detail: "Tap a thumb under it. The mirror adjusts how it talks to you.")
        ]
        case .jot: [
            .init(symbol: "square.grid.2x2", name: "Sorted for you", detail: "Journal, ledger, mood, sleep and more. One sentence can become several records."),
            .init(symbol: "arrow.uturn.backward", name: "Undo", detail: "Wrong result? Take it back right after saving."),
            .init(symbol: "keyboard", name: "Type instead", detail: "Switch to the keyboard when you can't speak.")
        ]
        case .journal: [
            .init(symbol: "calendar", name: "Calendar", detail: "See your days by week, month or year. Dots show what each day holds."),
            .init(symbol: "magnifyingglass", name: "List and search", detail: "Read entries day by day and find any word."),
            .init(symbol: "square.grid.2x2", name: "Library", detail: "Five categories and your own, each with its own records and input bar.")
        ]
        case .data: [
            .init(symbol: "externaldrive", name: "Backup", detail: "A passphrase-encrypted file you can restore on a new phone."),
            .init(symbol: "shippingbox", name: "Pack and manage", detail: "Export chosen categories or dates, or search and delete."),
            .init(symbol: "lock", name: "App lock", detail: "A PIN or Face ID to open the app.")
        ]
        }
    }

    /// Said where it matters: what leaves the phone.
    var note: LocalizedStringKey? {
        self == .data ? "Talk and Jot send your words to the AI model to reply and sort. We keep none of them." : nil
    }
}

struct GuideFeature: Identifiable {
    var symbol: String
    var name: LocalizedStringKey
    var detail: LocalizedStringKey
    var id: String { symbol }
}

struct GuideView: View {
    var onDone: () -> Void

    @State private var page: GuidePage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(onDone: @escaping () -> Void) {
        self.onDone = onDone
        var first = GuidePage.talk
        #if DEBUG
        first = DeveloperLaunchOptions.guidePage.flatMap(GuidePage.init(rawValue:)) ?? .talk
        #endif
        _page = State(initialValue: first)
    }

    private var isLast: Bool { page == GuidePage.allCases.last }

    var body: some View {
        TabView(selection: $page) {
            ForEach(GuidePage.allCases) { item in
                GuidePageView(page: item, isCurrent: item == page).tag(item)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(
            ZStack {
                Warmth.background
                RadialGradient(colors: [Color.accentColor.opacity(0.14), .clear], center: .top, startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
        )
        .safeAreaInset(edge: .top) {
            HStack {
                Spacer()
                Button("Skip", action: onDone)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .opacity(isLast ? 0 : 1)
                    .disabled(isLast)
            }
            .padding(.horizontal, 20)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 18) {
                PageDots(count: GuidePage.allCases.count, current: page.rawValue)
                Button {
                    if let next = GuidePage(rawValue: page.rawValue + 1) {
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { page = next }
                    } else {
                        onDone()
                    }
                } label: {
                    Text(isLast ? "Start" : "Next")
                        .contentTransition(.opacity)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.prominent)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .sensoryFeedback(.selection, trigger: page)
        .toolbarVisibility(.hidden, for: .navigationBar)
    }
}

private struct PageDots: View {
    var count: Int
    var current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: index == current ? 22 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: current)
        .accessibilityElement()
        .accessibilityLabel(Text("Page \(current + 1) of \(count)"))
    }
}

/// One area of the app: where it is, what it is for, and its three features. Scrolls at large text sizes.
private struct GuidePageView: View {
    var page: GuidePage
    var isCurrent: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Label(page.tab.name, systemImage: page.tab.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                Text(page.title)
                    .font(.system(.title, design: .serif).weight(.semibold))
                    .padding(.top, 16)
                    .accessibilityAddTraits(.isHeader)
                Text(page.summary)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                VStack(spacing: 12) {
                    ForEach(Array(page.features.enumerated()), id: \.element.id) { index, feature in
                        row(feature).appears(shown, step: index)
                    }
                }
                .padding(.top, 24)
                if let note = page.note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 16)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onChange(of: isCurrent, initial: true) { _, current in
            if reduceMotion { shown = true } else { shown = current }
        }
    }

    private func row(_ feature: GuideFeature) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: feature.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(feature.name).font(.headline)
                Text(feature.detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .warmCard()
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Rises into place, one after another.
    func appears(_ shown: Bool, step: Int) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .animation(.smooth(duration: 0.4).delay(0.05 + Double(step) * 0.12), value: shown)
    }
}
