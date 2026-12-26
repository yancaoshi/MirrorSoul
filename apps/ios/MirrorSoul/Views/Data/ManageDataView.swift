import SwiftUI

/// Everything kept on this device, in one searchable list: find it, select it, delete it.
struct ManageDataView: View {
    @Environment(AppModel.self) private var model
    @State private var items: [Item] = []
    @State private var summary = StorageSummary()
    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var age: Age = .any
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var confirming = false
    @State private var failed = false
    @State private var deletions = 0

    struct Item: Identifiable, Equatable {
        enum Kind: Equatable { case record(RecordCategory), message(ChatRole) }
        var id: String
        var kind: Kind
        var text: String
        var date: Date
    }

    enum Filter: Hashable { case all, talk, category(RecordCategory) }
    enum Age: Int, CaseIterable { case any = 0, month = 1, halfYear = 6, year = 12 }

    private var visible: [Item] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cutoff = age == .any ? nil : Calendar.current.date(byAdding: .month, value: -age.rawValue, to: Date())
        return items.filter { item in
            switch (filter, item.kind) {
            case (.all, _), (.talk, .message): break
            case (.category(let wanted), .record(let category)) where wanted == category: break
            default: return false
            }
            if let cutoff, item.date >= cutoff { return false }
            return words.isEmpty || item.text.localizedStandardContains(words)
        }
    }

    var body: some View {
        let shown = visible
        List {
            if query.isEmpty && !selecting {
                Section { StorageOverview(items: items, summary: summary) }
                    .listRowBackground(Warmth.card)
            }
            Section {
                ForEach(shown) { item in
                    row(item).listRowBackground(Warmth.card)
                }
            } header: {
                filters
            }
        }
        .warmPage()
        .overlay {
            if shown.isEmpty && !items.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .animation(.smooth(duration: 0.3), value: shown.map(\.id))
        .animation(.smooth(duration: 0.25), value: selecting)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        // Keep Select reachable while searching: "find it, then delete it" is the point of this screen.
        .searchPresentationToolbarBehavior(.avoidHidingContent)
        .navigationTitle(Text("Manage"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !items.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(selecting ? "Done" : "Select") {
                        selecting.toggle()
                        selected = []
                    }
                }
            }
        }
        .toolbar(selecting ? .hidden : .automatic, for: .tabBar)
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar(shown) } }
        // Never delete something that is no longer on screen.
        .onChange(of: shown.map(\.id)) { _, ids in selected.formIntersection(ids) }
        .confirmationDialog(Text("Delete \(selected.count) items?"), isPresented: $confirming, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
        } message: {
            Text("This can't be undone. If you might want them later, make a pack first.")
        }
        .alert(Text("Nothing was deleted."), isPresented: $failed) { Button("OK") {} }
        .sensoryFeedback(.selection, trigger: selected)
        .sensoryFeedback(.success, trigger: deletions)
        .task(id: model.revision) { reload() }
    }

    @ViewBuilder private func row(_ item: Item) -> some View {
        let content = HStack(alignment: .top, spacing: 12) {
            if selecting {
                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected.contains(item.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .contentTransition(.symbolEffect(.replace))
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            Image(systemName: item.symbol)
                .font(.footnote)
                .foregroundStyle(item.color)
                .frame(width: 30, height: 30)
                .background(item.color.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.text).font(.system(.body, design: .serif)).lineLimit(2).foregroundStyle(Color.primary)
                Text("\(item.label) · \(item.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())

        if selecting {
            Button { selected.formSymmetricDifference([item.id]) } label: { content }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
        } else {
            content
                .swipeActions {
                    Button {
                        selected = [item.id]
                        confirming = true
                    } label: { Label("Delete", systemImage: "trash") }
                    .tint(.red)
                }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Age", selection: $age) {
                        Text("Any time").tag(Age.any)
                        Text("Older than a month").tag(Age.month)
                        Text("Older than 6 months").tag(Age.halfYear)
                        Text("Older than a year").tag(Age.year)
                    }
                } label: {
                    Image(systemName: age == .any ? "clock" : "clock.badge.checkmark")
                        .frame(width: 44, height: 36)
                        .background(Warmth.soft, in: Capsule())
                }
                .accessibilityLabel(Text("Age"))
                chip(.all, Text("All"), "tray.full", .accentColor)
                chip(.talk, Text("Talk"), "bubble.left", .accentColor)
                ForEach(RecordCategory.allCases) { category in
                    chip(.category(category), Text(category.title), category.symbol, category.tint)
                }
            }
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .textCase(nil)
    }

    private func chip(_ value: Filter, _ title: Text, _ symbol: String, _ color: Color) -> some View {
        ToggleChip(title: title, symbol: symbol, color: color, isOn: filter == value) { filter = value }
    }

    private func selectionBar(_ shown: [Item]) -> some View {
        HStack(spacing: 12) {
            Button {
                selected = selected.count == shown.count ? [] : Set(shown.map(\.id))
            } label: {
                Text(!shown.isEmpty && selected.count == shown.count ? "None" : "All").frame(minWidth: 60)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            Button { confirming = true } label: {
                Text("Delete \(selected.count)")
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.red)
            .disabled(selected.isEmpty)
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Warmth.background)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func reload() {
        let records = ((try? model.database.entries()) ?? []).map { Item(id: $0.id, kind: .record($0.category), text: $0.body, date: $0.occurredAt) }
        let messages = ((try? model.database.messages()) ?? []).filter { $0.role != .event }
            .map { Item(id: $0.id, kind: .message($0.role), text: $0.content, date: $0.createdAt) }
        items = (records + messages).sorted { $0.date > $1.date }
        summary = (try? model.database.storageSummary()) ?? StorageSummary()
        if items.isEmpty { selecting = false }
    }

    private func delete() {
        let chosen = items.filter { selected.contains($0.id) }
        do {
            try model.database.deleteEntries(ids: chosen.filter { if case .record = $0.kind { true } else { false } }.map(\.id))
            try model.database.deleteMessages(ids: chosen.filter { if case .message = $0.kind { true } else { false } }.map(\.id))
            try? model.database.compact()
            deletions += 1
        } catch {
            failed = true
        }
        selected = []
        model.didChangeData()
    }
}

private extension ManageDataView.Item {
    var symbol: String { if case .record(let category) = kind { category.symbol } else { "bubble.left" } }
    var color: Color { if case .record(let category) = kind { category.tint } else { .accentColor } }
    var label: String {
        switch kind {
        case .record(let category): String(localized: category.title)
        case .message(.user): String(localized: "Me")
        case .message: String(localized: "Mirror")
        }
    }
}

/// Total size and one bar showing what it is made of.
private struct StorageOverview: View {
    var items: [ManageDataView.Item]
    var summary: StorageSummary

    private var shares: [(color: Color, count: Int)] {
        let records = RecordCategory.allCases.map { category in (category.tint, items.filter { $0.kind == .record(category) }.count) }
        return (records + [(Color.accentColor, summary.messageCount)]).filter { $0.1 > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(summary.totalBytes.fileSize)
                    .font(.system(.title2, design: .serif).weight(.semibold))
                    .contentTransition(.numericText())
                Spacer()
                Text("\(summary.recordCount) records · \(summary.messageCount) messages")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let total = max(shares.reduce(0) { $0 + $1.count }, 1)
                let room = geo.size.width - CGFloat(max(shares.count - 1, 0)) * 2
                HStack(spacing: 2) {
                    ForEach(Array(shares.enumerated()), id: \.offset) { _, share in
                        Rectangle().fill(share.color).frame(width: max(0, room * CGFloat(share.count) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 10)
            .background(Warmth.soft)
            .clipShape(Capsule())
            .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
    }
}
