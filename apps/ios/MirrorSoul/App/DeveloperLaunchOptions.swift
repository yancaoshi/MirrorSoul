#if DEBUG
import Foundation

/// Launch arguments for simulator runs and UI tests. Compiled into Debug builds only;
/// App Store builds contain none of this. Documented in apps/ios/README.md.
///
/// - `-ms-reset`: start from a clean install state (deletes all local data).
/// - `-ms-skip-intro`: go straight to the tab bar.
/// - `-ms-sample-data`: add a few sample records when the store is empty.
/// - `-ms-sample-stats`: add three weeks of spending, blood pressure, weight and runs.
/// - `-ms-sample-talk`: add a short conversation that ended 35 minutes ago (check-in card, rating replies).
@MainActor
enum DeveloperLaunchOptions {
    static func apply(to model: AppModel, arguments: [String] = ProcessInfo.processInfo.arguments) {
        if arguments.contains("-ms-reset") {
            model.deleteAllData()
        }
        if let value = value(after: "-ms-hue", in: arguments), let hue = Double(value) {
            model.settings.hue = hue
        }
        if let value = value(after: "-ms-brightness", in: arguments), let brightness = Brightness(rawValue: value) {
            model.settings.brightness = brightness
        }
        if arguments.contains("-ms-skip-intro") {
            model.settings.onboardingDone = true
        }
        if arguments.contains("-ms-sample-talk"), (try? model.database.messages().isEmpty) ?? false {
            // A conversation that ended 35 minutes ago: enough for the check-in card and for rating replies.
            for (index, (role, text)) in sampleTalk.enumerated() {
                _ = try? model.database.addMessage(role: role, content: text, face: .honest,
                                                   now: Date().addingTimeInterval(TimeInterval(-40 * 60 + index * 60)))
            }
            model.didChangeData()
        }
        if arguments.contains("-ms-sample-stats") {
            for daysAgo in 0..<21 {
                let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
                let wave = Decimal((daysAgo * 7) % 11)
                var drafts = [RecordDraft(category: .ledger, body: "Lunch", data: LedgerData(amount: 28 + wave, spend: .food, account: daysAgo % 3 == 0 ? "Cash" : "Visa").json)]
                if daysAgo % 4 == 0 {
                    drafts.append(RecordDraft(category: .ledger, body: "Taxi", data: LedgerData(amount: 40 + wave, spend: .transport, account: "PayPal").json))
                    drafts.append(RecordDraft(category: .health, body: "Went for a run", data: RecordData(measures: [Measure(name: "Running distance", value: 3 + wave / 4, unit: "km", kind: .sum)]).json))
                }
                if daysAgo % 2 == 0 {
                    drafts.append(RecordDraft(category: .health, body: "Blood pressure", data: RecordData(measures: [
                        Measure(name: "Systolic pressure", value: 120 + wave, unit: "mmHg", kind: .level),
                        Measure(name: "Diastolic pressure", value: 76 + wave / 2, unit: "mmHg", kind: .level)]).json))
                }
                if daysAgo % 3 == 0 {
                    drafts.append(RecordDraft(category: .health, body: "Headache again", data: RecordData(measures: [
                        Measure(name: "Headache", text: daysAgo % 9 == 0 ? "strong" : "mild", kind: .label)]).json))
                }
                if daysAgo == 7 {
                    drafts.append(RecordDraft(category: .health, body: "Body weight 151 lbs", data: RecordData(measures: [
                        Measure(name: "Body weight", value: 151, unit: "lbs", kind: .level)]).json))
                }
                if daysAgo % 5 == 0 {
                    drafts.append(RecordDraft(category: .health, body: "Weight", data: RecordData(measures: [Measure(name: "Weight", value: 68 + wave / 10, unit: "kg", kind: .level)]).json))
                }
                _ = try? model.database.add(drafts, source: .manual, occurredAt: day)
            }
            _ = try? model.database.add([RecordDraft(category: .ledger, body: "Salary", data: LedgerData(amount: 9000, income: true, account: "Checking account").json)], source: .manual)
            model.didChangeData()
        }
        if arguments.contains("-ms-sample-data"), (try? model.database.entries().isEmpty) ?? false {
            _ = try? model.database.add(sampleRecords, source: .manual)
            // A few earlier days so the calendar has something to show.
            for (daysAgo, drafts) in earlier {
                let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
                _ = try? model.database.add(drafts, source: .manual, occurredAt: day)
            }
            model.didChangeData()
        }
    }

    /// `-ms-isolated <name>`: throwaway data for UI tests: in-memory records, separate preferences, key and PIN.
    /// The same name keeps preferences and PIN across relaunches. The app's real data is never opened.
    static func isolatedModel() -> AppModel? {
        guard let name = value(after: "-ms-isolated", in: ProcessInfo.processInfo.arguments),
              let database = try? AppDatabase.inMemory(), let defaults = UserDefaults(suiteName: name) else { return nil }
        let keychain = KeychainStore(service: name)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let model = AppModel(database: database, defaults: defaults, keychain: keychain,
                             lock: AppLock(defaults: defaults, keychain: keychain), safetySnapshot: SafetySnapshot(folder: folder))
        model.schedulesNotifications = false
        apply(to: model)
        return model
    }

    /// `-ms-guide-page 0…3`: open the first-run guide on that page.
    static var guidePage: Int? {
        value(after: "-ms-guide-page", in: ProcessInfo.processInfo.arguments).flatMap(Int.init)
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    /// `-ms-open <SettingsRoute>`: with `-ms-tab settings`, open that screen.
    static var settingsRoute: SettingsRoute? {
        value(after: "-ms-open", in: ProcessInfo.processInfo.arguments).flatMap(SettingsRoute.init(rawValue:))
    }

    /// `-ms-hue 0…1`, `-ms-brightness light|dark|system`: set the theme for a screenshot run.
    /// `-ms-tab talk|journal|library|settings`: open on that tab (anything else opens Talk).
    static var initialTab: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-ms-tab"), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    static let earlier: [(Int, [RecordDraft])] = [
        (1, [RecordDraft(category: .journal, body: "Beautiful sunset on the way home. I stood there for a while."), RecordDraft(category: .mood, body: "Calm, a little homesick")]),
        (2, [RecordDraft(category: .ledger, body: "Coffee 28"), RecordDraft(category: .sleep, body: "Slept seven and a half hours, woke up rested")]),
        (4, [RecordDraft(category: .journal, body: "Told someone my idea for the first time. They didn't interrupt me."), RecordDraft(category: .people, body: "Sam likes lattes without sugar"), RecordDraft(category: .ideas, body: "Make a year in review just for me")]),
        (6, [RecordDraft(category: .health, body: "Ran three kilometers, knee a bit sore")])
    ]

    static let sampleTalk: [(ChatRole, String)] = [
        (.user, "My boss criticized me in front of everyone again."),
        (.assistant, "In front of everyone. That part probably stings more than the criticism."),
        (.user, "I've honestly been trying so hard."),
        (.assistant, "All that effort, and in that moment nobody seemed to see it."),
        (.user, "Whatever. I still have work tomorrow."),
        (.assistant, "Then put today down for now. Tomorrow can wait until tomorrow.")
    ]

    static let sampleRecords: [RecordDraft] = [
        RecordDraft(category: .journal, body: "Snapped at my sister. What I really wanted to say was: I am tired."),
        RecordDraft(category: .ledger, body: "Lunch 35, noodles with Sam"),
        RecordDraft(category: .mood, body: "A bit down. Sam is leaving for a new job"),
        RecordDraft(category: .books, body: "Finished The Remains of the Day"),
        RecordDraft(category: .sleep, body: "Only five hours of sleep again"),
        RecordDraft(category: .ideas, body: "Try two hours without my phone this weekend")
    ]
}
#endif
