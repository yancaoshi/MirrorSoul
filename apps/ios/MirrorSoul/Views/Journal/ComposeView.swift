import SwiftUI

/// Typing a record (UI_SPEC §4.6). Speaking goes through the Jot tab instead.
struct ComposeView: View {
    var category: RecordCategory
    /// A day picked in the calendar; nil = now. Past days keep the current time of day.
    var day: Date? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saveFailed = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextField("What happened?", text: $text, axis: .vertical)
                .font(.system(.body, design: .serif))
                .lineSpacing(8)
                .focused($focused)
                .padding(20)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Warmth.background.ignoresSafeArea())
                .navigationTitle(Text(category.title))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save() }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .onAppear { focused = true }
                .saveFailedAlert($saveFailed)
        }
        .presentationDetents([.medium, .large])
    }

    private var occurredAt: Date? {
        guard let day, !Calendar.current.isDateInToday(day) else { return nil }
        let calendar = Calendar.current
        let time = calendar.dateComponents([.hour, .minute, .second], from: Date())
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: time.second ?? 0, of: day)
    }

    private func save() {
        do {
            _ = try model.database.add([RecordDraft(category: category, body: text)], source: .manual, occurredAt: occurredAt)
            model.didChangeData()
            dismiss()
        } catch {
            saveFailed = true // the words stay in the field
        }
    }
}
