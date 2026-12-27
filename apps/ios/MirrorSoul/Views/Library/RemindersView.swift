import SwiftUI
import UserNotifications

/// Reminders (PRD C10): what is coming, what has no time, what is done. Deliberately not a task manager.
struct RemindersView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var entries: [RecordEntry] = []
    @State private var notificationsOff = false
    @State private var pendingDelete: RecordEntry?

    var body: some View {
        let now = Date()
        let coming = entries.compactMap { entry in entry.reminder.next(after: now).map { (entry, $0) } }
            .sorted { $0.1 < $1.1 }.map(\.0)
        let done = entries.filter { $0.reminder.done }
        // No time, or a one-off whose time has passed without being ticked.
        let open = entries.filter { !$0.reminder.done && $0.reminder.next(after: now) == nil }
        List {
            if notificationsOff && !coming.isEmpty {
                Section {
                    Button("Notifications are off. Turn them on in Settings.") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(.footnote)
                }
                .listRowBackground(Warmth.card)
            }
            section("Upcoming", coming)
            section("Waiting", open)
            section("Done", done)
            if entries.isEmpty {
                Text("Nothing to remind you of. Say “remind me…”.")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Warmth.card)
            }
        }
        .warmPage()
        .animation(.smooth, value: entries)
        .navigationDestination(for: RecordEntry.self) { EntryDetailView(entryID: $0.id) }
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
        .task(id: model.revision) { entries = (try? model.database.entries(in: .reminders)) ?? [] }
        .task(id: scenePhase) {
            notificationsOff = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
        }
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ items: [RecordEntry]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { entry in
                    row(entry)
                        .listRowBackground(Warmth.card)
                        .swipeActions {
                            Button(role: .destructive) { pendingDelete = entry } label: { Label("Delete", systemImage: "trash") }
                        }
                }
            }
        }
    }

    private func row(_ entry: RecordEntry) -> some View {
        let reminder = entry.reminder
        return HStack(spacing: 12) {
            // A repeating reminder has no "done": delete it, or change how often it repeats.
            if reminder.repeats == .none {
                Button {
                    var changed = reminder
                    changed.done.toggle()
                    try? model.database.setData(id: entry.id, data: changed.json)
                    model.didChangeData()
                } label: {
                    Image(systemName: reminder.done ? "checkmark.circle.fill" : "circle").font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(reminder.done ? "Not done" : "Done"))
            } else {
                Image(systemName: "repeat").font(.body).foregroundStyle(.secondary).frame(width: 22)
            }
            NavigationLink(value: entry) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.body).strikethrough(reminder.done).lineLimit(2)
                    Text(verbatim: reminder.summary).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
}
