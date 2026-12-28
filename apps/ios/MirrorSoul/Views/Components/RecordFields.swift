import SwiftUI

/// A record being edited, before saving it for the first time or again.
struct RecordEdit: Equatable {
    var category: RecordCategory
    var body: String
    var date: Date
    var amount: String
    var income: Bool
    var spend: SpendCategory
    var account: String
    var measures: [Measure]
    /// One text field per measure; an emptied one is removed.
    var values: [String]
    var rings: Bool
    var due: Date
    var repeats: ReminderData.Repeat
    var alarm: Bool
    var tags: [String]
    /// A tag being typed; it counts even if Return was never pressed.
    var typedTag = ""
    private let originalReminder: ReminderData
    private let originalCategory: RecordCategory
    private let originalData: String?

    init(_ entry: RecordEntry) {
        category = entry.category
        body = entry.body
        date = entry.occurredAt
        let ledger = entry.ledger
        amount = ledger.amount.map { "\($0)" } ?? ""
        income = ledger.income
        spend = ledger.spend
        account = ledger.account ?? ""
        measures = entry.measures
        values = entry.measures.map { measure in measure.value.map { "\($0)" } ?? measure.text ?? "" }
        let reminder = entry.category == .todo ? entry.reminder : ReminderData()
        originalReminder = reminder
        rings = reminder.due != nil
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        due = reminder.due ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        repeats = reminder.repeats
        alarm = reminder.alarm
        tags = entry.tags
        originalCategory = entry.category
        originalData = entry.data
    }

    var allTags: [String] { Tags.clean(tags + typedTag.split(separator: ",").map(String.init)) }

    /// What `entries.data` should hold after this edit.
    var data: String? {
        if category == .ledger {
            let account = account.trimmingCharacters(in: .whitespacesAndNewlines)
            return LedgerData(amount: Self.number(amount), income: income, spend: income ? .other : spend,
                              account: account.isEmpty ? nil : account).json
        }
        if category == .todo {
            var reminder = ReminderData(due: rings ? due : nil, repeats: rings ? repeats : .none, done: originalReminder.done, alarm: rings && alarm)
            // A new time brings a finished reminder back.
            if reminder.due != originalReminder.due { reminder.done = false }
            return reminder.json
        }
        guard originalCategory != .ledger, originalData != nil else { return nil }
        let kept = zip(measures, values).compactMap { measure, typed -> Measure? in
            var measure = measure
            if measure.kind == .label {
                let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                measure.text = text
                return text.isEmpty ? nil : measure
            }
            measure.value = Self.number(typed)
            return measure.value == nil ? nil : measure
        }
        return RecordData(measures: kept).json
    }

    static func number(_ typed: String) -> Decimal? {
        Decimal(string: typed.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// The fields of a record: category, what was read from the words, when, and the words.
struct RecordFields: View {
    @Binding var edit: RecordEdit

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Picker("Category", selection: $edit.category) {
                ForEach(RecordCategory.allCases) { category in
                    Label { Text(category.title) } icon: { Image(systemName: category.symbol) }
                        .tag(category)
                }
            }
            if edit.category == .ledger {
                VStack(spacing: 12) {
                    LabeledContent {
                        TextField("Amount", text: $edit.amount)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("record.amount")
                    } label: { Text("Amount") }
                    Picker("Kind", selection: $edit.income) {
                        Text("Expense").tag(false)
                        Text("Income").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if !edit.income {
                        LabeledContent {
                            Picker("Spent on", selection: $edit.spend) {
                                ForEach(SpendCategory.allCases) { spend in Text(spend.title).tag(spend) }
                            }
                        } label: { Text("Spent on") }
                    }
                    LabeledContent {
                        TextField("Account", text: $edit.account).multilineTextAlignment(.trailing)
                    } label: { Text("Account") }
                }
                .warmCard()
            } else if edit.category == .todo {
                VStack(spacing: 12) {
                    Toggle("Remind me", isOn: $edit.rings.animation(.smooth))
                    if edit.rings {
                        DatePicker("At", selection: $edit.due)
                        LabeledContent {
                            Picker("Repeat", selection: $edit.repeats) {
                                ForEach(ReminderData.Repeat.allCases) { Text($0.title).tag($0) }
                            }
                        } label: { Text("Repeat") }
                        Picker("Ring as", selection: $edit.alarm) {
                            Text("Notification").tag(false)
                            Text("Alarm").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if edit.alarm {
                            Text("Rings even in silent mode, until you stop it.")
                                .font(.footnote).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .warmCard()
            } else if !edit.measures.isEmpty {
                VStack(spacing: 12) {
                    ForEach(Array(edit.measures.enumerated()), id: \.offset) { index, measure in
                        LabeledContent {
                            HStack(spacing: 6) {
                                TextField(measure.kind == .label ? "Text" : "Number", text: $edit.values[index])
                                    .keyboardType(measure.kind == .label ? .default : .decimalPad)
                                    .multilineTextAlignment(.trailing)
                                if let unit = measure.unit { Text(verbatim: unit) }
                            }
                        } label: { Text(verbatim: measure.name) }
                    }
                }
                .warmCard()
            }
            if edit.category != .todo {
                DatePicker("When", selection: $edit.date, in: ...max(Date(), edit.date))
            }
            TextField("Text", text: $edit.body, axis: .vertical)
                .font(.system(.body, design: .serif))
                .lineSpacing(6)
            VStack(alignment: .leading, spacing: 10) {
                Text("Tags").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                TagEditor(tags: $edit.tags, typed: $edit.typedTag)
            }
        }
    }
}
