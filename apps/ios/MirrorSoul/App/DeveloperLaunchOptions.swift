#if DEBUG
import Foundation

/// Launch arguments for simulator runs and UI tests. Compiled into Debug builds only;
/// App Store builds contain none of this. Documented in apps/ios/README.md.
///
/// - `-ms-reset`: start from a clean install state (deletes all local data).
/// - `-ms-skip-intro`: go straight to the tab bar.
/// - `-ms-sample-data`: add a few sample records when the store is empty.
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
        (1, [RecordDraft(category: .journal, body: "下班路上看到很好的晚霞，站了一会儿。"), RecordDraft(category: .mood, body: "平静，有点想家")]),
        (2, [RecordDraft(category: .ledger, body: "咖啡 28"), RecordDraft(category: .sleep, body: "睡了七个半小时，醒来很轻松")]),
        (4, [RecordDraft(category: .journal, body: "第一次把想法讲给别人听，对方没有打断我。"), RecordDraft(category: .people, body: "小林喜欢不加糖的拿铁"), RecordDraft(category: .ideas, body: "做一个只给自己看的年度回顾")]),
        (6, [RecordDraft(category: .health, body: "跑步三公里，膝盖有点酸")])
    ]

    static let sampleTalk: [(ChatRole, String)] = [
        (.user, "今天又被领导当众批评了。"),
        (.assistant, "当众被说，那种委屈比批评本身还难受。"),
        (.user, "我其实已经很努力了。"),
        (.assistant, "你说已经很努力了，可那一刻好像谁都没看见。"),
        (.user, "算了，明天还得上班。"),
        (.assistant, "嗯，先把今天放下。明天的事明天再说。")
    ]

    static let sampleRecords: [RecordDraft] = [
        RecordDraft(category: .journal, body: "和妹妹吵了一句。其实我想说的是：我很累。"),
        RecordDraft(category: .ledger, body: "午饭 35，和小林吃面"),
        RecordDraft(category: .mood, body: "有点失落，小林换了新工作"),
        RecordDraft(category: .books, body: "读完了《长日留痕》"),
        RecordDraft(category: .sleep, body: "又只睡了五个小时"),
        RecordDraft(category: .ideas, body: "周末试试不看手机两个小时")
    ]
}
#endif
