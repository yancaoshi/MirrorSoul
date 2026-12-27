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
        return HStack(alignment: .top, spacing: 8) {
            Button {
                editing = record
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: record.category.symbol)
                        .foregroundStyle(record.category.tint)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.category.title).font(.caption).foregroundStyle(.secondary)
                        if !facts.isEmpty {
                            Text(verbatim: facts).font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        Text(record.body).font(.footnote).lineLimit(3).multilineTextAlignment(.leading)
                        if record.category == .reminders && record.reminder.due == nil {
                            Label("Tap to set a time", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
                        }
                        if record.category == .ledger && record.ledger.amount == nil {
                            Label("No amount", systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "pencil").font(.footnote).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("review.record")
            Button {
                withAnimation(.smooth) { records.removeAll { $0.id == record.id } }
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).frame(width: 32, height: 32)
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text("Remove"))
        }
        .warmCard(padding: 12)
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
