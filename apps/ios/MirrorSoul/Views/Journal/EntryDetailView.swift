import SwiftUI

/// One record: read, edit, move to another category, delete (UI_SPEC §4.5).
struct EntryDetailView: View {
    var entryID: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var choosingPaper = false
    @State private var entry: RecordEntry?
    @State private var editing = false
    @State private var draft: RecordEdit?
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
                                Text(verbatim: data.amountText ?? "—")
                                    .font(.system(.title, design: .serif).monospacedDigit())
                            }
                            .warmCard()
                            if let account = data.account {
                                LabeledContent { Text(verbatim: account) } label: { Text("Account") }
                                    .warmCard()
                            }
                        }
                        if entry.category == .todo && !editing {
                            Label { Text(verbatim: entry.reminder.summary) } icon: { Image(systemName: entry.reminder.due == nil ? "circle.dotted" : entry.reminder.alarm ? "alarm" : "bell") }
                                .warmCard()
                        }
                        if !entry.measures.isEmpty && !editing {
                            VStack(spacing: 12) {
                                ForEach(Array(entry.measures.enumerated()), id: \.offset) { _, measure in
                                    LabeledContent {
                                        Text(verbatim: measure.valueText).font(.title3.monospacedDigit()).foregroundStyle(.primary)
                                    } label: { Text(verbatim: measure.name) }
                                }
                            }
                            .warmCard()
                        }

                        if editing, let binding = Binding($draft) {
                            RecordFields(edit: binding)
                        } else {
                            Text(entry.body)
                                .font(.system(.body, design: .serif))
                                .foregroundStyle(paper?.ink ?? Color.primary)
                                .lineSpacing(10)
                                .textSelection(.enabled)
                            if !entry.tags.isEmpty {
                                FlowLayout {
                                    ForEach(entry.tags, id: \.self) { tag in
                                        NavigationLink { CategoryView(scope: model.scope(for: tag)) } label: { TagChip(tag: tag) }
                                            .buttonStyle(.pressableCard)
                                            .accessibilityIdentifier("tag.\(tag)")
                                    }
                                }
                            }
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
                        .disabled(draft?.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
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
        draft = RecordEdit(entry)
        editing = true
    }

    private func save() {
        guard let draft, let entry else { return }
        do {
            try model.database.updateEntry(id: entryID, body: draft.body, category: draft.category, data: draft.data,
                                           occurredAt: draft.date == entry.occurredAt ? nil : draft.date, tags: draft.allTags)
            editing = false
            model.didChangeData()
        } catch {
            saveFailed = true // keep editing, keep the words
        }
    }
}
