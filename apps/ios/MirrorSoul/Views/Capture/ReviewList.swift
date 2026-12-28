import SwiftUI

/// What was understood, before it is saved: each record can be opened and corrected, or left out.
struct ReviewList: View {
    @Binding var records: [RecordEntry]
    var onSave: () -> Void

    @State private var editing: RecordEntry?

    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(records) { record in
                        row(record)
                    }
                }
            }
            Button(action: onSave) {
                Text("Save").frame(maxWidth: .infinity)
            }
            .buttonStyle(.prominent)
            .controlSize(.large)
            .disabled(records.isEmpty)
            .accessibilityIdentifier("review.save")
        }
        .sheet(item: $editing) { record in
            DraftEditor(record: record) { changed in
                if let index = records.firstIndex(where: { $0.id == changed.id }) { records[index] = changed }
            }
        }
    }

    private func row(_ record: RecordEntry) -> some View {
        let day = Calendar.current.isDateInToday(record.occurredAt) ? "" : record.occurredAt.formatted(.dateTime.month().day().weekday())
        let facts = [record.facts, day].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 0) {
            Button {
                editing = record
            } label: {
                HStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: record.category.symbol)
                        .foregroundStyle(record.category.tint)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label(record)).font(.caption)
                            .foregroundStyle(record.change?.kind == .cancel ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        if let change = record.change, let before = change.before(record), before.facts != record.facts || change.kind == .cancel {
                            Text(verbatim: before.facts.isEmpty ? String(localized: "Any time") : before.facts)
                                .font(.footnote.monospacedDigit()).strikethrough().foregroundStyle(.secondary)
                        }
                        if !facts.isEmpty, record.change?.kind != .cancel, !record.reminder.done {
                            Text(verbatim: facts).font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        Text(record.body).font(.footnote).lineLimit(3).multilineTextAlignment(.leading)
                        if record.category == .todo && record.reminder.due == nil {
                            Text("Any time").font(.footnote).foregroundStyle(.secondary)
                        }
                        if !record.tags.isEmpty { TagLine(tags: record.tags) }
                        if record.category == .ledger && record.ledger.amount == nil {
                            Label("No amount", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if record.change.map({ $0.kind == .edit }) ?? true { action("pencil") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(record.change.map { $0.kind != .edit } ?? false)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("review.record")
            if let change = record.change, change.candidates.count > 1 { which(change, record) }
            Button {
                withAnimation(.smooth) { records.removeAll { $0.id == record.id } }
            } label: {
                action("xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Remove"))
        }
        .padding(.trailing, -6)
        .warmCard(padding: 12)
    }

    private func label(_ record: RecordEntry) -> LocalizedStringResource {
        switch record.change?.kind {
        case .edit: "Change"
        case .done: "Mark as done"
        case .cancel: "Delete"
        case nil: record.category.title
        }
    }

    /// Several to-dos fit what was said: the user picks.
    private func which(_ change: TodoChange, _ record: RecordEntry) -> some View {
        Menu {
            ForEach(change.candidates) { candidate in
                Button {
                    if let index = records.firstIndex(where: { $0.id == record.id }) { records[index] = change.applied(to: candidate) }
                } label: {
                    Text(verbatim: [candidate.body, candidate.facts].filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
        } label: { action("arrow.left.arrow.right") }
            .accessibilityLabel(Text("Choose another one"))
            .accessibilityIdentifier("review.which")
    }

    /// Edit and Remove are a pair: same size, same line, each as big as a finger.
    private func action(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 34, height: 34)
            .background(Warmth.soft, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

private struct DraftEditor: View {
    var record: RecordEntry
    var onDone: (RecordEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var edit: RecordEdit

    init(record: RecordEntry, onDone: @escaping (RecordEntry) -> Void) {
        self.record = record
        self.onDone = onDone
        _edit = State(initialValue: RecordEdit(record))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                RecordFields(edit: $edit).padding(20)
            }
            .background(Warmth.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        var changed = record
                        changed.category = edit.category
                        changed.body = edit.body
                        changed.data = edit.data
                        changed.tags = edit.allTags
                        changed.occurredAt = edit.date
                        onDone(changed)
                        dismiss()
                    }
                    .disabled(edit.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
