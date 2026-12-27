import SwiftUI

/// The ledger as a table (PRD B10): each column header filters or sorts what is below it, and the
/// total follows the filters.
struct LedgerView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [RecordEntry] = []
    @State private var range: Range = .all
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var spends: Set<SpendCategory> = []
    @State private var accounts: Set<String> = []
    @State private var sort: Sort = .newest
    @State private var choosingDates = false
    @State private var pendingDelete: RecordEntry?

    enum Range: String, CaseIterable, Identifiable {
        case all, week, month, year, custom
        var id: String { rawValue }
        var title: LocalizedStringResource {
            switch self {
            case .all: "All time"
            case .week: "This week"
            case .month: "This month"
            case .year: "This year"
            case .custom: "Custom"
            }
        }
    }

    enum Sort { case newest, oldest, largest, smallest }

    private var dates: ClosedRange<Date>? {
        let calendar = Calendar.current
        switch range {
        case .all: return nil
        case .week, .month, .year:
            let period: RecordPeriod = range == .week ? .week : (range == .month ? .month : .year)
            let interval = period.interval(containing: Date())
            return interval.start...interval.end.addingTimeInterval(-1)
        case .custom:
            let start = calendar.startOfDay(for: from)
            let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: max(to, from))) ?? to
            return start...end.addingTimeInterval(-1)
        }
    }

    private var rows: [RecordEntry] {
        let filtered = entries.filter { entry in
            if let dates, !dates.contains(entry.occurredAt) { return false }
            if !accounts.isEmpty, !accounts.contains(entry.ledger.account ?? "") { return false }
            return spends.isEmpty || (!entry.ledger.income && spends.contains(entry.ledger.spend))
        }
        switch sort {
        case .newest: return filtered.sorted { $0.occurredAt > $1.occurredAt }
        case .oldest: return filtered.sorted { $0.occurredAt < $1.occurredAt }
        case .largest: return filtered.sorted { ($0.ledger.amount ?? 0) > ($1.ledger.amount ?? 0) }
        case .smallest: return filtered.sorted { ($0.ledger.amount ?? 0) < ($1.ledger.amount ?? 0) }
        }
    }

    var body: some View {
        let shown = rows
        List {
            Section {
                totals(shown)
            }
            .listRowBackground(Warmth.card)
            Section {
                ForEach(shown) { entry in
                    NavigationLink(value: entry) { LedgerRow(entry: entry) }
                        .listRowBackground(Warmth.card)
                        .swipeActions {
                            Button(role: .destructive) { pendingDelete = entry } label: { Label("Delete", systemImage: "trash") }
                        }
                }
                if shown.isEmpty {
                    Text(entries.isEmpty ? "Nothing recorded yet" : "Nothing matches these filters")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .listRowBackground(Warmth.card)
                }
            } header: {
                header
            }
        }
        .warmPage()
        .animation(.smooth(duration: 0.3), value: shown.map(\.id))
        .sensoryFeedback(.selection, trigger: range)
        .sensoryFeedback(.selection, trigger: spends)
        .sensoryFeedback(.selection, trigger: accounts)
        .sensoryFeedback(.selection, trigger: sort)
        .navigationDestination(for: RecordEntry.self) { EntryDetailView(entryID: $0.id) }
        .sheet(isPresented: $choosingDates) {
            NavigationStack {
                Form {
                    DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
                    DatePicker("To", selection: $to, in: from...max(from, Date()), displayedComponents: .date)
                }
                .warmPage()
                .navigationTitle(Text("Dates"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { choosingDates = false } } }
            }
            .presentationDetents([.medium])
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
        .task(id: model.revision) { entries = (try? model.database.entries(in: .ledger)) ?? [] }
    }

    /// Accounts that were ever named, for the filter.
    private var knownAccounts: [String] { Set(entries.compactMap(\.ledger.account)).sorted() }

    private func totals(_ shown: [RecordEntry]) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Spent").font(.footnote).foregroundStyle(.secondary)
                Text(shown.spent.money)
                    .font(.system(.title, design: .serif).weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .accessibilityIdentifier("ledger.spent")
            }
            Spacer()
            if shown.earned > 0 {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Income").font(.footnote).foregroundStyle(.secondary)
                    Text(shown.earned.money)
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Column headers

    private var header: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Range", selection: Binding(get: { range }, set: { range = $0; if $0 == .custom { choosingDates = true } })) {
                    ForEach(Range.allCases) { Text($0.title).tag($0) }
                }
                Divider()
                Picker("Sort", selection: $sort) {
                    Text("Newest first").tag(Sort.newest)
                    Text("Oldest first").tag(Sort.oldest)
                }
            } label: {
                column(range == .all ? "Date" : range.title, active: range != .all)
            }
            .accessibilityIdentifier("ledger.column.date")
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button {
                    spends = []
                    accounts = []
                } label: {
                    if spends.isEmpty, accounts.isEmpty { Label("All", systemImage: "checkmark") } else { Text("All") }
                }
                ForEach(SpendCategory.allCases) { spend in
                    Toggle(isOn: Binding(get: { spends.contains(spend) },
                                         set: { if $0 { spends.insert(spend) } else { spends.remove(spend) } })) {
                        Label { Text(spend.title) } icon: { Image(systemName: spend.symbol) }
                    }
                }
                if !knownAccounts.isEmpty {
                    Section("Account") {
                        ForEach(knownAccounts, id: \.self) { account in
                            Toggle(isOn: Binding(get: { accounts.contains(account) },
                                                 set: { if $0 { accounts.insert(account) } else { accounts.remove(account) } })) {
                                Text(verbatim: account)
                            }
                        }
                    }
                }
            } label: {
                column(filterTitle, active: !spends.isEmpty || !accounts.isEmpty)
            }
            .accessibilityIdentifier("ledger.column.category")
            .frame(maxWidth: .infinity)
            Menu {
                Picker("Sort", selection: $sort) {
                    Text("Largest first").tag(Sort.largest)
                    Text("Smallest first").tag(Sort.smallest)
                    Text("Newest first").tag(Sort.newest)
                }
            } label: {
                column("Amount", active: sort == .largest || sort == .smallest)
            }
            .accessibilityIdentifier("ledger.column.amount")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .textCase(nil)
        .padding(.vertical, 4)
    }

    private var filterTitle: LocalizedStringResource {
        switch (spends.count, accounts.count) {
        case (0, 0): "Category"
        case (1, 0): spends.first!.title
        case (0, 1): "\(accounts.first!)"
        default: "\(spends.count + accounts.count) filters"
        }
    }

    private func column(_ title: LocalizedStringResource, active: Bool) -> some View {
        HStack(spacing: 3) {
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
            Image(systemName: active ? "line.3.horizontal.decrease.circle.fill" : "chevron.down").imageScale(.small)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

private struct LedgerRow: View {
    var entry: RecordEntry

    var body: some View {
        let data = entry.ledger
        HStack(spacing: 12) {
            Text(entry.occurredAt, format: .dateTime.month(.twoDigits).day(.twoDigits))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 40, alignment: .leading)
            Image(systemName: data.income ? "arrow.down.circle" : data.spend.symbol)
                .foregroundStyle(RecordCategory.ledger.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(data.income ? LocalizedStringResource("Income") : data.spend.title).font(.subheadline.weight(.medium))
                    if let account = data.account {
                        Text(verbatim: account).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Text(entry.body).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(verbatim: data.amountText ?? "—")
                .font(.body.monospacedDigit())
                .foregroundStyle(data.income ? Color.green : Color.primary)
        }
        .accessibilityElement(children: .combine)
    }
}
