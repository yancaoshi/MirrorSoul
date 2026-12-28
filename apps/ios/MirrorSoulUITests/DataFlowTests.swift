import XCTest

/// Taps through the flows that guard people's data. Every run uses `-ms-isolated`, so the app's real data is never touched.
final class DataFlowTests: XCTestCase {
    private var app: XCUIApplication!
    private var isolation = ""

    override func setUp() {
        continueAfterFailure = false
        isolation = "uitest-" + UUID().uuidString
    }

    private func launch(_ screen: String? = nil, tab: String = "settings") {
        app = XCUIApplication()
        app.launchArguments = ["-ms-isolated", isolation, "-ms-skip-intro", "-ms-sample-data", "-ms-tab", tab,
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if let screen { app.launchArguments += ["-ms-open", screen] }
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }
    }

    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), "no button \(label)", file: file, line: line)
        button.tap()
    }

    func testBackupIsCreatedVerifiedAndOffered() {
        launch("backup")
        tap("Back up")
        XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Create"].isEnabled)
        tap("Generate")
        snap("ui-passphrase")
        tap("Create")
        XCTAssertTrue(app.staticTexts["Checked, and it opens."].waitForExistence(timeout: 20))
        snap("ui-ready")
        tap("Save")
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
    }

    func testPackCountsFollowTheSelection() {
        launch("pack")
        let count = app.descendants(matching: .any)["pack.count"].firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 8))
        XCTAssertTrue(waitFor(count, label: "14 records · 0 messages"), count.label)
        tap("pack.journal") // not the Journal tab
        XCTAssertTrue(waitFor(count, label: "11 records · 0 messages"), count.label)
        snap("ui-pack")
    }

    func testManageSearchSelectAndDelete() {
        launch("manage")
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 8))
        snap("ui-manage")
        // Other tabs keep their own off-screen search fields, so tap the one under this title.
        let field = app.navigationBars["Manage"].frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.midX, dy: field.maxY - 32)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        app.typeText("35")
        tap("Select")
        tap("All")
        XCTAssertTrue(app.buttons["Delete 1"].waitForExistence(timeout: 5))
        snap("ui-select")
        tap("Delete 1")
        tap("Delete")
        XCTAssertTrue(app.staticTexts["No Results for “35”"].waitForExistence(timeout: 5))
        snap("ui-deleted")
    }

    func testLockCoversTheAppAfterRelaunchAndOpensWithThePIN() {
        launch("lock")
        let toggle = app.switches["App lock"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        sleep(2) // the page is still being pushed right after launch and swallows a tap
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        enter("204816")
        XCTAssertTrue(app.staticTexts["Once more"].waitForExistence(timeout: 5))
        enter("204816")
        XCTAssertTrue(app.buttons["Change PIN"].waitForExistence(timeout: 8))

        launch("lock")
        XCTAssertTrue(app.buttons["Forgot"].waitForExistence(timeout: 8))
        snap("ui-locked")
        XCTAssertFalse(app.buttons["Change PIN"].isHittable)
        enter("111111")
        XCTAssertTrue(app.buttons["Forgot"].exists)
        enter("204816")
        XCTAssertTrue(app.buttons["Forgot"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Change PIN"].isHittable)
    }

    private func waitFor(_ element: XCUIElement, label: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 6) == .completed
    }

    func testFeedbackTeachesTheMirrorAndShowsInSettings() {
        app = XCUIApplication()
        app.launchArguments = ["-ms-isolated", isolation, "-ms-skip-intro", "-ms-sample-talk", "-ms-tab", "talk",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.staticTexts["How did our last talk feel?"].waitForExistence(timeout: 10), "no check-in after a finished conversation")
        snap("ui-checkin")
        app.buttons["Not now"].tap()
        XCTAssertTrue(app.staticTexts["How did our last talk feel?"].waitForNonExistence(timeout: 5))
        for reply in ["In front of everyone. That part probably stings more than the criticism.", "All that effort, and in that moment nobody seemed to see it."] {
            XCTAssertTrue(app.staticTexts[reply].waitForExistence(timeout: 5))
            // One tap on the thumb under that reply: the replies are first, second in order.
            app.buttons.matching(identifier: "Not quite").element(boundBy: reply.hasPrefix("In front") ? 0 : 1).tap()
            tap("Said too much")
            if reply.hasPrefix("In front") { snap("ui-reasons") }
            tap("Done")
            XCTAssertTrue(app.buttons.matching(identifier: "Not quite").element(boundBy: reply.hasPrefix("In front") ? 0 : 1).waitForExistence(timeout: 5))
        }
        app.tabBars.buttons["Settings"].tap()
        let mirror = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mirror'")).firstMatch // "Mirror, Honest"
        XCTAssertTrue(mirror.waitForExistence(timeout: 5))
        mirror.tap()
        XCTAssertTrue(app.staticTexts["Says less"].waitForExistence(timeout: 5), "two 'said too much' ratings should teach saying less")
        snap("ui-mirror")
    }

    func testFirstRunShowsTheGuideOnceThenReachesTalk() {
        app = XCUIApplication()
        app.launchArguments = ["-ms-isolated", isolation, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        for title in ["Talk with your mirror", "Jot by voice", "Journal and library", "Your data"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 8), "missing guide page \(title)")
            if title != "Your data" { tap("Next") }
        }
        tap("Start")
        // The open-source build has no model yet, so it asks for one; "Later" goes on to the app.
        tap("Later")
        XCTAssertTrue(app.tabBars.buttons["Talk"].waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Talk"].waitForExistence(timeout: 8), "the guide must show only once")
    }

    func testStatisticsForMoneyAndForAnyNumbers() {
        app = XCUIApplication()
        app.launchArguments = ["-ms-isolated", isolation, "-ms-skip-intro", "-ms-sample-stats", "-ms-tab", "library",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        for (category, expected) in [("Ledger", "What it went on"), ("Health", "Systolic pressure")] {
            let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", category)).firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 10), category)
            card.tap()
            tap("Statistics")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", expected)).firstMatch.waitForExistence(timeout: 5), expected)
            sleep(1)
            snap("ui-stats-\(category)")
            if category == "Health" {
                // "Weight" in kg and "Body weight" in lbs become one line.
                let merge = app.buttons["stats.merge"]
                XCTAssertTrue(merge.waitForExistence(timeout: 5))
                merge.tap()
                XCTAssertTrue(merge.waitForNonExistence(timeout: 5))
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Body weight'")).firstMatch.exists)
                snap("ui-stats-merged")
                for _ in 0..<3 { app.swipeUp() }
                XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'mild'")).firstMatch.exists)
                snap("ui-stats-words")
            }
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    func testImportShowsWhatItFoundThenSavesAndUndoes() {
        app = XCUIApplication()
        app.launchArguments = ["-ms-isolated", isolation, "-ms-skip-intro", "-ms-sample-import", "-ms-tab", "settings", "-ms-open", "importing",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let save = app.buttons["import.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        snap("ui-import-preview")
        save.tap()
        XCTAssertTrue(app.staticTexts["3 records imported"].waitForExistence(timeout: 8))
        snap("ui-import-done")
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ledger' AND label CONTAINS '3'")).firstMatch.waitForExistence(timeout: 8))
        app.tabBars.buttons["Settings"].tap()
        tap("Undo import")
        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ledger' AND label CONTAINS 'Empty'")).firstMatch.waitForExistence(timeout: 8))
    }

    /// With scripted speech: the recognizer starts over after each silence, and nothing said may be lost.
    func testSpeakingPausingAndTypingKeepTheWords() {
        app = XCUIApplication()
        app.launchArguments = ["-ms-isolated", isolation, "-ms-skip-intro", "-ms-sample-speech", "-ms-tab", "journal",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.tabBars.buttons["Jot"].tap()
        func words(_ text: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        XCTAssertTrue(words("Visa. Then I walked").waitForExistence(timeout: 15), "the second sentence replaced the first")
        snap("ui-voice-1-speaking")
        app.buttons["Pause"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Resume"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(words("Lunch was 35").exists)
        snap("ui-voice-2-paused")
        app.buttons["Resume"].firstMatch.tap()
        XCTAssertTrue(words("nobody was around. I should").waitForExistence(timeout: 20))
        XCTAssertTrue(words("Lunch was 35").exists)
        snap("ui-voice-3-long")
        app.buttons["Type"].firstMatch.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS 'Lunch was 35'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6), "typing starts with what was said")
        snap("ui-voice-4-typing")
        XCTAssertTrue(app.buttons["capture.send"].isHittable)
    }

    func testTheAppIconCanBeChangedAndPutBack() {
        launch()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Icon'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for choice in ["dog", "man", "woman", "cat"] {
            let button = app.buttons["icon.\(choice)"]
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            button.tap()
            // iOS announces the change itself.
            let ok = system.buttons["OK"].firstMatch.waitForExistence(timeout: 8) ? system.buttons["OK"].firstMatch : app.buttons["OK"].firstMatch
            // The first tap can land while the alert is still arriving.
            for _ in 0..<3 where ok.waitForExistence(timeout: 2) {
                sleep(1)
                ok.tap()
            }
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND isSelected == true", "icon.\(choice)")).firstMatch.waitForExistence(timeout: 8), choice)
            snap("ui-icon-" + choice)
        }
    }

    func testLedgerColumnsFilterAndCalendarHasWeekMonthYear() {
        launch(tab: "library")
        let ledger = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ledger'")).firstMatch
        XCTAssertTrue(ledger.waitForExistence(timeout: 8))
        ledger.tap()
        let spent = app.staticTexts["ledger.spent"]
        XCTAssertTrue(spent.waitForExistence(timeout: 8))
        XCTAssertTrue(waitFor(spent, label: "63"), spent.label) // 35 lunch + 28 coffee
        snap("ui-ledger")
        tap("ledger.column.date")
        tap("This week")
        snap("ui-ledger-week-filter")
        tap("ledger.column.date")
        tap("All time") // the sample coffee is two days old and may fall in last week
        tap("ledger.column.category")
        tap("Food")
        XCTAssertTrue(waitFor(spent, label: "63"), spent.label) // both are food
        tap("Calendar")
        for period in ["Week", "Month", "Year"] {
            tap(period)
            sleep(1)
            snap("ui-ledger-" + period.lowercased())
        }
    }

    private func enter(_ pin: String) {
        for digit in pin { tap(String(digit)) }
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// A tag gets a place of its own, what it holds shows there, and removing the place keeps the records.
    func testATagBecomesACategoryAndCanBeRemovedAgain() {
        launch(tab: "library")
        for name in ["Journal", "Ledger", "Health", "To-do", "Notes"] {
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch.waitForExistence(timeout: 8), name)
        }
        snap("library-five")
        app.buttons["library.new"].tap()
        let name = app.textFields["shelf.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap()
        name.typeText("Books")
        snap("shelf-editor")
        app.navigationBars.buttons["Save"].tap()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Books' AND label CONTAINS 'record'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        snap("library-shelf")
        card.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Remains of the Day'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        snap("shelf-list")
        row.tap()
        tap("tag.Books")
        XCTAssertTrue(app.textFields["Add to Books"].firstMatch.waitForExistence(timeout: 8) || app.textViews["Add to Books"].firstMatch.exists, "a tag opens its place")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        tap("More")
        tap("Remove")
        app.buttons.matching(NSPredicate(format: "label == 'Remove'")).allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(app.buttons["library.new"].waitForExistence(timeout: 8))
        XCTAssertFalse(card.exists)
        XCTAssertTrue(app.buttons["Books"].firstMatch.waitForExistence(timeout: 8), "the tag is still there")
    }

    /// A record can be moved to To-do by hand, set to ring as an alarm, and ticked off.
    func testATodoIsEditedAndTicked() {
        launch(tab: "journal")
        tap("List") // the last view is remembered
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Snapped at my sister'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        tap("Edit")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Category'")).firstMatch.tap()
        tap("To-do")
        let remind = app.switches["Remind me"].firstMatch
        XCTAssertTrue(remind.waitForExistence(timeout: 8))
        remind.switches.firstMatch.exists ? remind.switches.firstMatch.tap() : remind.tap()
        tap("Alarm")
        XCTAssertTrue(app.staticTexts["Rings even in silent mode, until you stop it."].waitForExistence(timeout: 5))
        snap("todo-edit")
        app.navigationBars.buttons["Save"].tap()
        app.tabBars.buttons["Library"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'To-do'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Upcoming"].waitForExistence(timeout: 8))
        snap("todo-list")
        tap("Done")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Done ('")).firstMatch.waitForExistence(timeout: 8)
                      || app.staticTexts["Done (1)"].exists)
        snap("todo-done")
    }

    /// Something really arrives with the app closed. In the iOS 27.2 Simulator alarms are refused without asking (its
    /// alarm service can't show the prompt), so what arrives there is the notification that stands in for a refused
    /// alarm. The alarm itself has to be tried on a phone.
    func testAnAlarmThatIsRefusedArrivesAsANotification() {
        app = XCUIApplication()
        app.launchArguments = ["-ms-isolated", isolation, "-ms-skip-intro", "-ms-sample-alarm", "-ms-tab", "library",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = system.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 10) { allow.tap() } // asked only once per install
        XCUIDevice.shared.press(.home)
        let ringing = system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Take the bread out'")).firstMatch
        let rang = ringing.waitForExistence(timeout: 100)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "alarm"; shot.lifetime = .keepAlways; add(shot)
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("alarm.png"))
        }
        XCTAssertTrue(rang)
        for name in ["Stop", "Slide to stop", "Close"] where system.buttons[name].firstMatch.exists { system.buttons[name].firstMatch.tap(); break }
    }
}
