import SwiftUI

/// How long the conversation is kept. What mattered in it is already in the records.
enum ChatKeeping: Int, CaseIterable, Identifiable {
    case always = 0, week = 7, month = 30

    var id: Int { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .always: "Never"
        case .week: "After a week"
        case .month: "After a month"
        }
    }

    /// Messages before this moment go. Nil = none.
    func limit(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        self == .always ? nil : calendar.date(byAdding: .day, value: -rawValue, to: now)
    }
}

/// Clears the conversation by age, by hand or by itself (PRD B5).
struct ClearChatView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var messages: [StoredMessage] = []
    @State private var pending: Choice?

    private struct Choice: Identifiable, Equatable {
        var id: String
        var title: LocalizedStringKey
        /// Everything before this; nil = all of it.
        var limit: Date?
    }

    private var choices: [Choice] {
        [Choice(id: "week", title: "Older than a week", limit: ChatKeeping.week.limit()),
         Choice(id: "month", title: "Older than a month", limit: ChatKeeping.month.limit()),
         Choice(id: "all", title: "Everything", limit: nil)]
    }

    private func matching(_ choice: Choice) -> [StoredMessage] {
        messages.filter { message in choice.limit.map { message.createdAt < $0 } ?? true }
    }

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Group {
                    Section {
                        ForEach(choices) { choice in
                            let count = matching(choice).filter { $0.role != .event }.count
                            Button { pending = choice } label: {
                                HStack {
                                    Text(choice.title)
                                    Spacer()
                                    Text(count, format: .number).monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                            .foregroundStyle(count == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                            .disabled(count == 0)
                            .accessibilityIdentifier("clear.\(choice.id)")
                        }
                    } header: {
                        Text("Clear now")
                    } footer: {
                        Text("Messages and their photos go. What you saved to Journal, To-do and the rest stays.")
                    }
                    Section {
                        Picker("Clear by itself", selection: $settings.chatKeeping) {
                            ForEach(ChatKeeping.allCases) { Text($0.title).tag($0) }
                        }
                        .onChange(of: settings.chatKeeping) { model.clearOldChat() }
                    }
                }
                .listRowBackground(Warmth.card)
            }
            .warmPage()
            .navigationTitle(Text("Clear chat"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog(Text("Clear these messages?"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible, presenting: pending) { choice in
                Button("Clear", role: .destructive) {
                    model.clearChat(before: choice.limit)
                    dismiss()
                }
            } message: { _ in
                Text("This can't be undone.")
            }
            .task(id: model.revision) { messages = (try? model.database.messages()) ?? [] }
        }
        .presentationDetents([.medium, .large])
    }
}
