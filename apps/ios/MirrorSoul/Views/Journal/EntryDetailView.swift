import SwiftUI

/// One record: read, edit, move to another category, delete (UI_SPEC §4.5).
struct EntryDetailView: View {
    var entryID: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var entry: RecordEntry?
    @State private var editing = false
    @State private var draftBody = ""
    @State private var draftCategory: RecordCategory = .journal
    @State private var confirmDelete = false
    @State private var saveFailed = false

    var body: some View {
        Group {
            if let entry {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.occurredAt, format: .dateTime.weekday(.wide).month(.wide).day())
                                .font(.system(.title3, design: .serif).weight(.semibold))
                            HStack(spacing: 6) {
                                Image(systemName: entry.category.symbol)
                                    .foregroundStyle(entry.category.tint)
                                Text(entry.category.title)
                                Text(verbatim: "·")
                                Text(entry.occurredAt, format: .dateTime.hour().minute())
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        }

                        if editing {
                            Picker("Category", selection: $draftCategory) {
                                ForEach(RecordCategory.allCases) { category in
                                    Label { Text(category.title) } icon: { Image(systemName: category.symbol) }
                                        .tag(category)
                                }
                            }
                            TextField("Text", text: $draftBody, axis: .vertical)
                                .font(.system(.body, design: .serif))
                                .lineSpacing(6)
                        } else {
                            Text(entry.body)
                                .font(.system(.body, design: .serif))
                                .lineSpacing(10)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Warmth.background.ignoresSafeArea())
            } else {
                EmptyStateView(text: "This record no longer exists.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .saveFailedAlert($saveFailed)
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
        editing = true
    }

    private func save() {
        do {
            try model.database.updateEntry(id: entryID, body: draftBody, category: draftCategory)
            editing = false
            model.didChangeData()
        } catch {
            saveFailed = true // keep editing, keep the words
        }
    }
}
