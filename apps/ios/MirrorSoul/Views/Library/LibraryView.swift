import SwiftUI

/// Library tab (PRD B10): every category with its record count.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var counts: [RecordCategory: Int] = [:]

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(RecordCategory.allCases) { category in
                        NavigationLink(value: category) {
                            CategoryCard(category: category, count: counts[category] ?? 0)
                        }
                        .buttonStyle(.pressableCard)
                    }
                }
                .padding(16)
            }
            .background(Warmth.background.ignoresSafeArea())
            .navigationTitle(Text("Library"))
            .navigationDestination(for: RecordCategory.self) { category in
                CategoryView(category: category)
            }
            .task(id: model.revision) {
                counts = (try? model.database.counts()) ?? [:]
            }
        }
    }
}

private struct CategoryCard: View {
    var category: RecordCategory
    var count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: category.symbol)
                .font(.title3)
                .foregroundStyle(category.tint)
                .frame(width: 42, height: 42)
                .background(category.tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(category.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(.primary)
                // A quiet count; an empty shelf says "empty", not "0".
                Text(count == 0 ? LocalizedStringKey("Empty") : LocalizedStringKey("\(count) records"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .warmCard()
        .accessibilityElement(children: .combine)
    }
}

/// One category: its records plus an input bar scoped to it (UI_SPEC §4.4d).
/// Statements become records in this category; asking questions comes with AI search (PRD B11).
struct CategoryView: View {
    var category: RecordCategory

    @Environment(AppModel.self) private var model
    @State private var input = ""
    @State private var pane: Pane = .list
    /// Statistics appear once there is a number to show, or an earlier record to read one from.
    @State private var hasStats = false
    /// Typed words on their way through reading and checking.
    @State private var typedCapture: TypedCapture?
    @State private var speaking = false
    @State private var savedCount = 0

    enum Pane { case list, calendar, stats }

    var body: some View {
        Group {
            switch pane {
            case .calendar: RecordCalendarView(category: category, showsComposeButton: false)
            case .stats: StatsView(category: category)
            case .list:
                if category == .reminders {
                    RemindersView()
                } else if category == .ledger {
                    LedgerView()
                } else {
                    RecordListView(category: category, showsComposeButton: false)
                }
            }
        }
            .safeAreaInset(edge: .top, spacing: 0) {
                // Reminders are a list: the day they were written says nothing about them.
                if category != .reminders {
                Picker("View", selection: $pane.animation(.smooth)) {
                    Text("List").tag(Pane.list)
                    Text("Calendar").tag(Pane.calendar)
                    if hasStats { Text("Statistics").tag(Pane.stats) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Warmth.background)
                .sensoryFeedback(.selection, trigger: pane)
                }
            }
            .task(id: model.revision) {
                let entries = (try? model.database.entries(in: category)) ?? []
                hasStats = Stats.hasAny(entries) || (model.canTalk && !model.earlierRecords(in: category).isEmpty)
                if !hasStats, pane == .stats { pane = .list }
            }
            .navigationTitle(Text(category.title))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 8) {
                    TextField(String(localized: "Add to \(String(localized: category.title))"), text: $input, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Warmth.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Warmth.line, lineWidth: 0.5))
                        .onSubmit(add)
                    if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            speaking = true
                        } label: {
                            Image(systemName: "mic")
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel(Text("Speak"))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else {
                        Button(action: add) {
                            Image(systemName: "arrow.up")
                                .font(.body.weight(.semibold))
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.prominentCircle)
                        .accessibilityLabel(Text("Add"))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: input.isEmpty)
                .sensoryFeedback(.success, trigger: savedCount)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Warmth.background)
            }
            .sheet(isPresented: $speaking) {
                CaptureSheet(category: category)
            }
            .sheet(item: $typedCapture) { capture in
                // The words stay in the field until they are saved.
                CaptureSheet(category: category, typedText: capture.text) {
                    input = ""
                    savedCount += 1
                }
            }
    }

    private func add() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        typedCapture = TypedCapture(text: text)
    }

    private struct TypedCapture: Identifiable {
        let id = UUID()
        var text: String
    }
}
