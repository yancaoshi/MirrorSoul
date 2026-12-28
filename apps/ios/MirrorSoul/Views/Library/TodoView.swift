import SwiftUI
import UserNotifications

/// To-do (PRD C10): one list for what has a time and what hasn't. Deliberately not a task manager.
struct TodoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var entries: [RecordEntry] = []
    @State private var notificationsOff = false
    @State private var alarmsOff = false
    @State private var showsDone = false
    @State private var ticks = 0
    @State private var pendingDelete: RecordEntry?

    /// How a list of to-dos is divided. Overdue ones stay under Today until ticked.
    struct Sections: Equatable {
        var today: [RecordEntry] = []
        var upcoming: [RecordEntry] = []
        var anytime: [RecordEntry] = []
        var done: [RecordEntry] = []

        init(_ entries: [RecordEntry], now: Date = Date(), calendar: Calendar = .current) {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            var timed: [(entry: RecordEntry, date: Date)] = []
            for entry in entries {
                let data = entry.reminder
                if data.done { done.append(entry) } else if let date = data.shownDate(now: now, calendar: calendar) { timed.append((entry, date)) } else { anytime.append(entry) }
            }
            timed.sort { $0.date < $1.date }
            today = timed.filter { $0.date < tomorrow }.map(\.entry)
            upcoming = timed.filter { $0.date >= tomorrow }.map(\.entry)
            done.sort { $0.updatedAt > $1.updatedAt }
        }
    }

    var body: some View {
        let sections = Sections(entries)
        let ringing = (sections.today + sections.upcoming).map(\.reminder)
        List {
            if notificationsOff && ringing.contains(where: { !$0.alarm }) {
                settingsHint("Notifications are off. Turn them on in Settings.")
            }
            if alarmsOff && ringing.contains(where: \.alarm) {
                settingsHint("Alarms are off, so they come as notifications. Turn them on in Settings.")
            }
            section("Today", sections.today)
            section("Upcoming", sections.upcoming)
            section("Anytime", sections.anytime)
            if !sections.done.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsDone.animation(.smooth)) {
                        ForEach(sections.done) { row($0) }
                    } label: {
                        Text("Done (\(sections.done.count))").foregroundStyle(.secondary)
                    }
                    .listRowBackground(Warmth.card)
                }
            }
            if entries.isEmpty {
                Text("Nothing to do. Say “remind me…” or “I need to…”.")
                    .foregroundStyle(.secondary)
                    .listRowBackground(Warmth.card)
            }
        }
        .warmPage()
        .animation(.smooth, value: entries)
        .sensoryFeedback(.success, trigger: ticks)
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
        .task(id: model.revision) { entries = (try? model.database.entries(in: .todo)) ?? [] }
        .task(id: "\(scenePhase) \(model.revision)") {
            notificationsOff = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
            alarmsOff = AlarmScheduler.isDenied
        }
    }

    private func settingsHint(_ text: LocalizedStringKey) -> some View {
        Section {
            Button(text) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .font(.footnote)
        }
        .listRowBackground(Warmth.card)
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ items: [RecordEntry]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { row($0) }
            }
        }
    }

    private func row(_ entry: RecordEntry) -> some View {
        let reminder = entry.reminder
        let isLate = !reminder.done && (reminder.due.map { $0 < Date() } ?? false)
        return HStack(spacing: 12) {
            Button {
                var changed = reminder
                changed.tick()
                try? model.database.setData(id: entry.id, data: changed.json)
                ticks += 1
                model.didChangeData()
            } label: {
                Image(systemName: reminder.done ? "checkmark.circle.fill" : "circle").font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 32, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(reminder.done ? "Not done" : "Done"))
            NavigationLink(value: entry) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.body).strikethrough(reminder.done).foregroundStyle(reminder.done ? .secondary : .primary).lineLimit(2)
                    if reminder.due != nil {
                        HStack(spacing: 5) {
                            if reminder.alarm { Image(systemName: "alarm").accessibilityLabel(Text("Alarm")) }
                            Text(verbatim: reminder.summary).monospacedDigit()
                        }
                        .font(.footnote)
                        .foregroundStyle(isLate ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                }
            }
        }
        .listRowBackground(Warmth.card)
        .swipeActions {
            Button(role: .destructive) { pendingDelete = entry } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
