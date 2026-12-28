import SwiftUI

/// Library tab (PRD B10, C2): the built-in categories, the user's own, and every other tag.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [RecordEntry] = []
    @State private var shelves = ShelfList()
    @State private var editing: ShelfDraft?
    @State private var removing: Shelf?

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        let counts = Dictionary(grouping: entries, by: \.category).mapValues(\.count)
        let loose = Tags.counted(entries).filter { !shelves.hasShelf(for: $0.tag) }.prefix(40)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let tag = shelves.suggestion(in: entries) { suggestion(tag) }
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(RecordCategory.allCases) { category in
                            card(.category(category), counts[category] ?? 0)
                        }
                        ForEach(shelves.shelves) { shelf in
                            card(.shelf(shelf), entries.filter(shelf.holds).count)
                                .contextMenu {
                                    Button { editing = ShelfDraft(shelf: shelf) } label: { Label("Edit", systemImage: "pencil") }
                                    Button(role: .destructive) { removing = shelf } label: { Label("Remove", systemImage: "trash") }
                                }
                        }
                        Button { editing = ShelfDraft() } label: { NewCard() }
                            .buttonStyle(.pressableCard)
                            .accessibilityIdentifier("library.new")
                    }
                    if !loose.isEmpty {
                        Text("Tags")
                            .font(.system(.headline, design: .serif))
                            .padding(.top, 12)
                        FlowLayout {
                            ForEach(loose, id: \.tag) { item in
                                NavigationLink(value: RecordScope.tag(item.tag)) { TagChip(tag: item.tag, count: item.count) }
                                    .buttonStyle(.pressableCard)
                                    .accessibilityLabel(Text(verbatim: item.tag))
                                    .accessibilityValue(Text("\(item.count) records"))
                            }
                        }
                    }
                }
                .padding(16)
                .animation(.smooth, value: shelves)
            }
            .background(PageBackground())
            .navigationTitle(Text("Library"))
            .navigationDestination(for: RecordScope.self) { CategoryView(scope: $0) }
            .sheet(item: $editing) { draft in ShelfEditor(draft.shelf, tag: draft.tag) }
            .removeShelfDialog($removing) {}
            .task(id: model.revision) {
                entries = (try? model.database.entries()) ?? []
                shelves = model.shelves
            }
        }
    }

    private func card(_ scope: RecordScope, _ count: Int) -> some View {
        NavigationLink(value: scope) { ScopeCard(scope: scope, count: count) }.buttonStyle(.pressableCard)
    }

    /// Asked once per tag; "Not now" is remembered.
    private func suggestion(_ tag: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("You write about “\(tag)” often. Give it its own place here?").font(.subheadline)
            HStack(spacing: 10) {
                Button("Add it") { editing = ShelfDraft(tag: tag) }.buttonStyle(.borderedProminent)
                Button("No thanks") { model.updateShelves { $0.declined.append(tag) } }.buttonStyle(.bordered)
            }
        }
        .warmCard()
    }
}

/// What the editor opens with: a shelf to change, a tag to start from, or nothing.
struct ShelfDraft: Identifiable {
    let id = UUID()
    var shelf: Shelf? = nil
    var tag: String? = nil
}

extension View {
    func removeShelfDialog(_ shelf: Binding<Shelf?>, onRemoved: @escaping () -> Void) -> some View {
        modifier(RemoveShelfDialog(shelf: shelf, onRemoved: onRemoved))
    }
}

private struct RemoveShelfDialog: ViewModifier {
    @Binding var shelf: Shelf?
    var onRemoved: () -> Void
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.confirmationDialog(Text("Remove this category?"), isPresented: Binding(
            get: { shelf != nil }, set: { if !$0 { shelf = nil } }
        ), titleVisibility: .visible, presenting: shelf) { shelf in
            Button("Remove", role: .destructive) {
                // Removed on purpose: don't suggest it again.
                model.updateShelves { list in
                    list.shelves.removeAll { $0.id == shelf.id }
                    list.declined += shelf.tags.filter { !Tags.contains(list.declined, $0) }
                }
                onRemoved()
            }
        } message: { _ in
            Text("Its records and their tags stay.")
        }
    }
}

private struct ScopeCard: View {
    var scope: RecordScope
    var count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: scope.symbol)
                .font(.title3)
                .foregroundStyle(scope.tint)
                .frame(width: 42, height: 42)
                .background(scope.tint.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: scope.title)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                // A quiet count; an empty shelf says "empty", not "0".
                Text(count == 0 ? LocalizedStringKey("Empty") : LocalizedStringKey("\(count) records"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .warmCard(tint: scope.tint)
        .accessibilityElement(children: .combine)
    }
}

private struct NewCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "plus").font(.title3).frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text("New category").font(.system(.headline, design: .serif)).lineLimit(1).minimumScaleFactor(0.8)
                Text("Your own place").font(.footnote)
            }
        }
        .foregroundStyle(.secondary)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Warmth.radius, style: .continuous)
            .strokeBorder(Warmth.line, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One category, shelf or tag: its records plus an input bar scoped to it (UI_SPEC §4.4d).
/// Statements become records in it; asking questions comes with AI search (PRD B11).
struct CategoryView: View {
    @State private var scope: RecordScope

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: ShelfDraft?
    @State private var removing: Shelf?
    @State private var input = ""
    @State private var pane: Pane = .list
    /// Statistics appear once there is a number to show, or an earlier record to read one from.
    @State private var hasStats = false
    /// Typed words on their way through reading and checking.
    @State private var typedCapture: TypedCapture?
    @State private var speaking = false
    @State private var savedCount = 0

    enum Pane { case list, calendar, stats }

    init(scope: RecordScope) { _scope = State(initialValue: scope) }

    /// A tag looked at on its own is not a shelf yet.
    private var isLooseTag: Bool { scope.shelf?.id.hasPrefix("tag.") ?? false }

    var body: some View {
        Group {
            switch pane {
            case .calendar: RecordCalendarView(scope: scope, showsComposeButton: false)
            case .stats: StatsView(scope: scope)
            case .list:
                if scope.category == .todo {
                    TodoView()
                } else if scope.category == .ledger {
                    LedgerView()
                } else {
                    RecordListView(scope: scope, showsComposeButton: false)
                }
            }
        }
            .safeAreaInset(edge: .top, spacing: 0) {
                // To-dos are a list: the day they were written says nothing about them.
                if scope.category != .todo {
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
                // Its name or tags may just have changed.
                if let shelf = scope.shelf, !isLooseTag, let current = model.shelves.shelves.first(where: { $0.id == shelf.id }) { scope = .shelf(current) }
                let entries = (try? scope.entries(in: model.database)) ?? []
                let hasEarlier = scope.category.map { model.canTalk && !model.earlierRecords(in: $0).isEmpty } ?? false
                hasStats = Stats.hasAny(entries) || hasEarlier
                if !hasStats, pane == .stats { pane = .list }
            }
            .navigationTitle(Text(verbatim: scope.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let shelf = scope.shelf {
                    ToolbarItem(placement: .primaryAction) {
                        if isLooseTag {
                            Button { editing = ShelfDraft(tag: shelf.name) } label: { Image(systemName: "plus.square.on.square") }
                                .accessibilityLabel(Text("Make it a category"))
                        } else {
                            Menu {
                                Button { editing = ShelfDraft(shelf: shelf) } label: { Label("Edit", systemImage: "pencil") }
                                Button(role: .destructive) { removing = shelf } label: { Label("Remove", systemImage: "trash") }
                            } label: { Image(systemName: "ellipsis") }
                                .accessibilityLabel(Text("More"))
                        }
                    }
                }
            }
            .sheet(item: $editing) { draft in ShelfEditor(draft.shelf, tag: draft.tag) }
            .removeShelfDialog($removing) { dismiss() }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 8) {
                    TextField(String(localized: "Add to \(scope.title)"), text: $input, axis: .vertical)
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
                CaptureSheet(category: scope.category, addedTags: scope.addsTags, title: scope.title)
            }
            .sheet(item: $typedCapture) { capture in
                // The words stay in the field until they are saved.
                CaptureSheet(category: scope.category, addedTags: scope.addsTags, title: scope.title, typedText: capture.text) {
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
