import SwiftUI

/// One record: read, edit, move to another category, delete (UI_SPEC §4.5).
struct EntryDetailView: View {
    var entryID: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var choosingPaper = false
    @State private var draftAmount = ""
    @State private var draftSpend: SpendCategory = .other
    @State private var draftIncome = false
    @State private var entry: RecordEntry?
    @State private var editing = false
    @State private var draftBody = ""
    @State private var draftCategory: RecordCategory = .journal
    @State private var confirmDelete = false
    @State private var saveFailed = false

    /// Journal entries sit on the chosen paper; other records on the app's page.
    private var paper: JournalPaper? {
        entry?.category == .journal ? settings.paper.resolved(dark: scheme == .dark) : nil
    }

    var body: some View {
        Group {
            if let entry {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.occurredAt, format: .dateTime.weekday(.wide).month(.wide).day())
                                .font(.system(.title3, design: .serif).weight(.semibold))
                                .foregroundStyle(paper?.ink ?? Color.primary)
                            HStack(spacing: 6) {
                                Image(systemName: entry.category.symbol)
                                    .foregroundStyle(entry.category.tint)
                                Text(entry.category.title)
                                Text(verbatim: "·")
                                Text(entry.occurredAt, format: .dateTime.hour().minute())
                            }
                            .font(.footnote)
                            .foregroundStyle(paper?.secondaryInk ?? Color.secondary)
                        }
                        if entry.category == .ledger && !editing {
                            let data = entry.ledger
                            HStack(alignment: .firstTextBaseline) {
                                Label { Text(data.income ? LocalizedStringResource("Income") : data.spend.title) }
                                    icon: { Image(systemName: data.income ? "arrow.down.circle" : data.spend.symbol) }
                                    .foregroundStyle(RecordCategory.ledger.tint)
                                Spacer()
                                Text(verbatim: data.amount.map { (data.income ? "+" : "") + $0.money } ?? "—")
                                    .font(.system(.title, design: .serif).monospacedDigit())
                            }
                            .warmCard()
                        }

                        if editing {
                            Picker("Category", selection: $draftCategory) {
                                ForEach(RecordCategory.allCases) { category in
                                    Label { Text(category.title) } icon: { Image(systemName: category.symbol) }
                                        .tag(category)
                                }
                            }
                            if draftCategory == .ledger {
                                VStack(spacing: 12) {
                                    LabeledContent {
                                        TextField("Amount", text: $draftAmount)
                                            .keyboardType(.decimalPad)
                                            .multilineTextAlignment(.trailing)
                                    } label: { Text("Amount") }
                                    Picker("Kind", selection: $draftIncome) {
                                        Text("Expense").tag(false)
                                        Text("Income").tag(true)
                                    }
                                    .pickerStyle(.segmented)
                                    if !draftIncome {
                                        LabeledContent {
                                            Picker("Spent on", selection: $draftSpend) {
                                                ForEach(SpendCategory.allCases) { spend in Text(spend.title).tag(spend) }
                                            }
                                        } label: { Text("Spent on") }
                                    }
                                }
                                .warmCard()
                            }
                            TextField("Text", text: $draftBody, axis: .vertical)
                                .font(.system(.body, design: .serif))
                                .lineSpacing(6)
                        } else {
                            Text(entry.body)
                                .font(.system(.body, design: .serif))
                                .foregroundStyle(paper?.ink ?? Color.primary)
                                .lineSpacing(10)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background {
                    if let paper { PaperBackground(paper: paper) } else { Warmth.background.ignoresSafeArea() }
                }
                // Midnight paper in light mode still needs light controls, and the reverse.
                .environment(\.colorScheme, paper?.scheme ?? scheme)
                .toolbarColorScheme(paper?.scheme, for: .navigationBar)
                .animation(.smooth, value: paper)
            } else {
                EmptyStateView(text: "This record no longer exists.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .saveFailedAlert($saveFailed)
        .sheet(isPresented: $choosingPaper) {
            ScrollView { PaperPicker().padding(20) }
                .background(Warmth.background.ignoresSafeArea())
                .presentationDetents([.height(260)])
        }
        .toolbar {
            if editing {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { editing = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(draftBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if !editing && entry?.category == .journal {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        choosingPaper = true
                    } label: {
                        Image(systemName: "doc.richtext")
                    }
                    .accessibilityLabel(Text("Paper"))
                }
            }
            if !editing && entry != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        startEditing()
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel(Text("Edit"))
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(Text("Delete"))
                }
            }
        }
        .confirmationDialog(Text("Delete this record?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                try? model.database.deleteEntries(ids: [entryID])
                model.didChangeData()
                dismiss()
            }
        } message: {
            Text("This can't be undone.")
        }
        .task(id: model.revision) {
            entry = try? model.database.entry(id: entryID)
        }
    }

    private func startEditing() {
        guard let entry else { return }
        draftBody = entry.body
        draftCategory = entry.category
        let data = entry.ledger
        draftAmount = data.amount.map { "\($0)" } ?? ""
        draftSpend = data.spend
        draftIncome = data.income
        editing = true
    }

    private func save() {
        do {
            var data: String?
            if draftCategory == .ledger {
                let typed = draftAmount.replacingOccurrences(of: ",", with: ".")
                data = LedgerData(amount: Decimal(string: typed, locale: Locale(identifier: "en_US_POSIX")),
                                  income: draftIncome, spend: draftIncome ? .other : draftSpend).json
            }
            try model.database.updateEntry(id: entryID, body: draftBody, category: draftCategory, data: data)
            editing = false
            model.didChangeData()
        } catch {
            saveFailed = true // keep editing, keep the words
        }
    }
}
