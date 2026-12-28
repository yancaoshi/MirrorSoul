import SwiftUI

/// Journal tab (PRD §4.1 slot 2, C1a): a list by day with search, or a month calendar.
struct JournalView: View {
    @AppStorage(AppConfig.Keys.journalCalendar) private var showsCalendar = false

    var body: some View {
        NavigationStack {
            ZStack {
                if showsCalendar {
                    RecordCalendarView()
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                } else {
                    RecordListView(scope: .category(.journal))
                        .transition(.opacity.combined(with: .scale(scale: 1.02)))
                }
            }
            .animation(.smooth(duration: 0.3), value: showsCalendar)
            .navigationTitle(Text("Journal"))
            .toolbar {
                // Both views named in words, side by side: a lone icon in the corner was easy to miss.
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $showsCalendar) {
                        Text("List").tag(false)
                        Text("Calendar").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .sensoryFeedback(.selection, trigger: showsCalendar)
                }
            }
        }
    }
}

/// Records of one category, shelf or tag, grouped by local day. Shared by Journal and category views.
struct RecordListView: View {
    var scope: RecordScope
    /// Category views add their own input bar; Journal uses the compose button.
    var showsComposeButton = true

    @Environment(AppModel.self) private var model
    @State private var entries: [RecordEntry] = []
    @State private var query = ""
    @State private var composing = false
    @State private var pendingDelete: RecordEntry?
    /// Narrows the list to one tag.
    @State private var tag: String?

    /// The tags in this list worth filtering by; a list that is about one tag needs no chip for it.
    private var tagChoices: [String] {
        Tags.counted(entries).map(\.tag).filter { !Tags.contains(scope.shelf?.tags ?? [], $0) || (scope.shelf?.tags.count ?? 0) > 1 }.prefix(12).map { $0 }
    }

    private var filtered: [RecordEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let entries = tag.map { tag in entries.filter { Tags.contains($0.tags, tag) } } ?? entries
        guard !trimmed.isEmpty else { return entries }
        // A tag finds what the words don't say: "work" finds the day the boss was unfair.
        return entries.filter { entry in
            entry.body.localizedStandardContains(trimmed) || entry.tags.contains { $0.localizedStandardContains(trimmed) }
        }
    }

    private var days: [DaySection] {
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.occurredAt) }
        return grouped.keys.sorted(by: >).map { DaySection(day: $0, items: grouped[$0] ?? []) }
    }

    var body: some View {
        List {
            if !tagChoices.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(tagChoices, id: \.self) { choice in
                            let isOn = tag.map { Tags.same($0, choice) } ?? false
                            Button { withAnimation(.smooth) { tag = isOn ? nil : choice } } label: { TagChip(tag: choice, isOn: isOn) }
                                .buttonStyle(.pressableCard)
                                .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
            }
            ForEach(days) { section in
                Section(section.day.dayHeader) {
                    ForEach(section.items) { entry in
                        NavigationLink(value: entry) {
                            RecordRow(entry: entry, showsCategory: scope.category == nil)
                        }
                        .listRowBackground(Warmth.card)
                        .swipeActions {
                            Button(role: .destructive) {
                                pendingDelete = entry
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .warmPage(washed: showsComposeButton)
        .overlay {
            if entries.isEmpty {
                EmptyStateView(text: "Nothing recorded yet")
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query)
        .navigationDestination(for: RecordEntry.self) { entry in
            EntryDetailView(entryID: entry.id)
        }
        .toolbar {
            if showsComposeButton {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        composing = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel(Text("Compose"))
                }
            }
        }
        .sheet(isPresented: $composing) {
            ComposeView(category: scope.addsTo)
        }
        .confirmationDialog(Text("Delete this record?"), isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { entry in
            Button("Delete", role: .destructive) {
                try? model.database.deleteEntries(ids: [entry.id])
                model.didChangeData()
            }
        } message: { _ in
            Text("This can't be undone.")
        }
        .task(id: model.revision) {
            entries = (try? scope.entries(in: model.database)) ?? []
            if let chosen = tag, !Tags.contains(tagChoices, chosen) { tag = nil }
        }
    }
}

struct DaySection: Identifiable {
    var day: Date
    var items: [RecordEntry]
    var id: Date { day }
}

struct RecordRow: View {
    var entry: RecordEntry
    /// Only lists that mix categories need the icon.
    var showsCategory = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showsCategory {
                Image(systemName: entry.category.symbol)
                    .font(.footnote)
                    .foregroundStyle(entry.category.tint)
                    .frame(width: 30, height: 30)
                    .background(entry.category.tint.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if entry.source == .voice || entry.source == .chat {
                        Image(systemName: entry.source == .voice ? "mic" : "bubble.left")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .accessibilityLabel(entry.source == .voice ? Text("From voice") : Text("From chat"))
                    }
                    Spacer(minLength: 0)
                    Text(entry.occurredAt, format: .dateTime.hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // Show the words themselves: a journal row is a glimpse of the entry, not a title.
                Text(entry.body)
                    .font(.system(.body, design: .serif))
                    .lineSpacing(4)
                    .lineLimit(4)
                if !entry.tags.isEmpty { TagLine(tags: entry.tags) }
            }
        }
        .padding(.vertical, 4)
    }
}
