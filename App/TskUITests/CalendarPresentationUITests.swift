import UIKit
import XCTest

@MainActor final class CalendarPresentationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
    }

    func testReadFailureHidesCalendarAndSettingsRetryRecoversWithTasksUsable() throws {
        let failed = try launch("failure")
        assertCalendarHidden(failed)
        XCTAssertTrue(taskRow(named: "Prepare the release", app: failed).isHittable)
        openCalendarSettings(failed)
        let error = failed.staticTexts["calendar-read-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        tapTaskControl(failed.buttons["calendar-refresh"], app: failed)
        XCTAssertTrue(error.waitForNonExistence(timeout: 10))
        closeCalendarSettings(failed)
        XCTAssertTrue(event("Team offsite", failed).waitForExistence(timeout: 10))

        let app = try launch("many")
        XCTAssertTrue(event("Team offsite", app).waitForExistence(timeout: 10))
        capture("Many events top", app)
        let last = event("Planning session 18", app)
        XCTAssertTrue(revealTaskElement(last, in: "task-list", app: app, initialScrollUp: true))
        let task = taskRow(named: "Prepare the release", app: app)
        XCTAssertTrue(revealTaskElement(task, in: "task-list", app: app, initialScrollUp: true))
        capture("Many events tasks remain reachable", app)
        let complete = app.buttons["complete-task-row-" + String(task.identifier.dropFirst("task-".count))]
        XCTAssertTrue(revealTaskElement(complete, in: "task-list", app: app))
        tapTaskControl(complete, app: app)
        XCTAssertTrue(complete.waitForNonExistence(timeout: 10))
    }

    func testDisplayedDayCalendarKeepsTasksAndRestoresHoursAndVisibility() throws {
        let replica = UUID().uuidString
        let app = try launch("populated", replica: replica)
        let timed = event("Design review with the product team", app)
        XCTAssertTrue(timed.waitForExistence(timeout: 10))
        let task = taskRow(named: "Prepare the release", app: app)
        XCTAssertTrue(task.isHittable)
        XCTAssertTrue(event("Team offsite", app).label.contains("All day"))
        XCTAssertFalse(event("Overnight support", app).label.contains("Continues"))
        XCTAssertFalse(timed.label.contains("Hidden calendar name"))
        XCTAssertFalse(timed.label.contains("Hidden event location"))
        XCTAssertFalse(app.staticTexts["Calendar · Today"].exists)
        XCTAssertEqual(dayOverview(app).value as? String, "8:00–18:00")
        for title in ["Team offsite", "Overnight support", "Design review with the product team", "Untitled event"] {
            let displayed = event(title, app)
            XCTAssertTrue(displayed.exists)
            XCTAssertLessThanOrEqual(displayed.frame.maxY, task.frame.minY)
        }
        capture("Calendar strip above the task list", app)
        let originalEventID = timed.identifier
        browseDay(1, app: app)
        let nextDayEvent = event("Design review with the product team", app)
        let refreshed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in nextDayEvent.exists && nextDayEvent.identifier != originalEventID }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [refreshed], timeout: 10), .completed)
        XCTAssertFalse(taskRow(named: "Prepare the release", app: app).exists)
        XCTAssertTrue(event("Untitled event", app).exists)
        XCTAssertTrue(dayOverview(app).exists)
        capture("Displayed next day reads its Calendar events", app)
        browseDay(4, app: app)
        app.buttons["planner-date-pill"].press(forDuration: 0.7)
        XCTAssertTrue(task.waitForExistence(timeout: 10))
        XCTAssertTrue(task.isHittable)
        XCTAssertEqual(timed.identifier, originalEventID)
        XCTAssertLessThanOrEqual(timed.frame.maxY, task.frame.minY)
        capture("Returning to Today retains task dates and events", app)
        openCalendarSettings(app)
        let start = app.steppers["calendar-start-hour"]
        XCTAssertEqual(start.value as? String, "08:00")
        XCTAssertEqual(app.steppers["calendar-end-hour"].value as? String, "18:00")
        for _ in 0..<3 { tapTaskControl(start.buttons["calendar-start-hour-Increment"], app: app) }
        XCTAssertEqual(start.value as? String, "11:00")
        for id in ["presentation", "personal", "empty"] {
            XCTAssertEqual(app.switches["calendar-visibility-" + id].value as? String, "1")
        }
        setCalendarVisibility("calendar-visibility-personal", visible: false, app: app)
        closeCalendarSettings(app)
        XCTAssertTrue(event("Untitled event", app).waitForNonExistence(timeout: 10))
        browseDay(1, app: app)
        XCTAssertTrue(timed.waitForExistence(timeout: 10))
        XCTAssertFalse(event("Untitled event", app).exists)
        app.terminate()

        let configured = try launch("populated", replica: replica)
        let overview = dayOverview(configured)
        XCTAssertTrue(overview.waitForExistence(timeout: 10))
        XCTAssertEqual(overview.value as? String, "11:00–18:00")
        let outsideHours = event("Design review with the product team", configured)
        XCTAssertTrue(outsideHours.exists)
        XCTAssertLessThanOrEqual(overview.frame.maxY, outsideHours.frame.minY)
        XCTAssertLessThanOrEqual(outsideHours.frame.maxY, taskRow(named: "Prepare the release", app: configured).frame.minY)
        capture("Saved hours keep out-of-hours events above tasks", configured)
        XCTAssertFalse(event("Untitled event", configured).exists)
        openCalendarSettings(configured)
        XCTAssertEqual(configured.switches["calendar-visibility-personal"].value as? String, "0")
        setCalendarVisibility("calendar-visibility-presentation", visible: false, app: configured)
        closeCalendarSettings(configured)
        assertCalendarHidden(configured)
        XCTAssertTrue(taskRow(named: "Prepare the release", app: configured).isHittable)
        openCalendarSettings(configured)
        setCalendarVisibility("calendar-visibility-personal", visible: true, app: configured)
        closeCalendarSettings(configured)
        XCTAssertTrue(event("Untitled event", configured).waitForExistence(timeout: 10))
        XCTAssertFalse(event("Team offsite", configured).exists)
    }

    func testLocalCalendarEventHandoff() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TSK_UI_ISOLATED_SIMULATOR"] == "1")
        let token = UUID().uuidString
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = token
        app.launchEnvironment["TSK_UI_ISOLATED_SIMULATOR"] = "1"
        if app.state != .notRunning { app.terminate() }
        app.resetAuthorizationStatus(for: .calendar)
        app.launchEnvironment["TSK_TEST_CALENDAR_FIXTURE"] = token
        addTeardownBlock {
            app.terminate()
            app.launchEnvironment.removeValue(forKey: "TSK_TEST_CALENDAR_FIXTURE")
            app.launchEnvironment["TSK_TEST_CALENDAR_CLEANUP"] = token
            app.launch()
            XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20))
            app.terminate()
            app.resetAuthorizationStatus(for: .calendar)
        }
        app.launch()
        openWorkspaceView("Today", app: app)
        openCalendarSettings(app)
        let enable = app.buttons["calendar-request-access"]
        enable.tap()
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 15))
        let allow = try XCTUnwrap(alert.buttons.allElementsBoundByIndex.first {
            $0.label.lowercased().hasPrefix("allow") && !$0.label.lowercased().contains("only")
        }, alert.debugDescription)
        allow.tap()
        XCTAssertTrue(enable.waitForNonExistence(timeout: 20))
        closeCalendarSettings(app)
        let calendar = XCUIApplication(bundleIdentifier: "com.apple.mobilecal")
        for name in ["Calendar fixture timed", "Calendar fixture all day"] {
            let target = event(name, app)
            XCTAssertTrue(target.waitForExistence(timeout: 10))
            target.tap()
            XCTAssertTrue(calendar.wait(for: .runningForeground, timeout: 30), "Calendar must come to the foreground after tapping \(name)")
            let title = calendar.staticTexts.matching(identifier: "event-details-title-text")
                .matching(NSPredicate(format: "label == %@", name)).firstMatch
            let welcome = calendar.buttons.matching(identifier: "Continue")
            var continueButton: XCUIElement?
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                continueButton = welcome.allElementsBoundByIndex.first { !$0.frame.isEmpty }
                return continueButton != nil || title.exists
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, "Calendar must show onboarding or the requested event")
            continueButton?.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(title.waitForExistence(timeout: 5), "Calendar must open the event named \(name)")
            app.activate()
        }
    }

    private func browseDay(_ offset: Int, app: XCUIApplication) {
        let pill = app.buttons["planner-date-pill"]
        let day = Date(timeIntervalSince1970: Double(pill.value as! String)!)
        let destination = Calendar.current.date(byAdding: .day, value: offset, to: day)!
        pill.tap()
        let date = app.buttons["planner-date-\(Int(destination.timeIntervalSince1970))"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        date.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", String(Int(destination.timeIntervalSince1970))), object: pill)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
    }

    private func assertCalendarHidden(_ app: XCUIApplication) {
        assertTodayTaskList(app)
        XCTAssertFalse(dayOverview(app).exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'calendar-event-'")).firstMatch.exists)
        XCTAssertFalse(app.buttons["calendar-request-access"].exists)
        XCTAssertFalse(app.buttons["calendar-refresh"].exists)
        XCTAssertFalse(app.staticTexts["calendar-read-error"].exists)
        XCTAssertFalse(app.staticTexts["Calendar · Today"].exists)
    }

    private func openCalendarSettings(_ app: XCUIApplication) {
        tapTaskControl(app.buttons["workspace-settings"], app: app)
        let calendar = app.buttons["calendar-display-settings"]
        XCTAssertTrue(revealTaskElement(calendar, in: "workspace-settings-list", app: app, requireFullVisibility: true))
        tapTaskControl(calendar, app: app)
        XCTAssertTrue(app.collectionViews["calendar-display-settings-form"].waitForExistence(timeout: 10))
    }

    private func closeCalendarSettings(_ app: XCUIApplication) {
        tapTaskControl(app.navigationBars["Calendar"].buttons.firstMatch, app: app)
        tapTaskControl(app.buttons["close-workspace-settings"], app: app)
    }

    private func launch(_ state: String, replica: String = UUID().uuidString) throws -> XCUIApplication {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = replica
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_UI_ISOLATED_SIMULATOR"] = "1"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = state
        let record: [String: Any] = ["id": replica, "attributes": [["key": "description", "value": "Prepare the release"], ["key": "status", "value": "pending"], ["key": "scheduled", "value": "1792108800"]]]
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try JSONSerialization.data(withJSONObject: [record]), as: UTF8.self)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20))
        openWorkspaceView("Today", app: app)
        return app
    }

    private func event(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "calendar-event-", title)).firstMatch
    }

    private func dayOverview(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "calendar-day-overview").firstMatch
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Calendar presentation \(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor extension XCTestCase {
    func setCalendarVisibility(_ identifier: String, visible: Bool, app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.switches[identifier].firstMatch
        guard revealTaskElement(row, in: "calendar-display-settings-form", app: app, requireFullVisibility: true, file: file, line: line) else { return }
        let control = row.switches.firstMatch.exists ? row.switches.firstMatch : row
        guard control.isEnabled, control.isHittable else {
            XCTFail("Calendar switch is not ready: \(identifier)", file: file, line: line)
            return
        }
        recordTaskSwitchInteraction(row: row, selected: control, phase: "before", app: app)
        // The native switch's press recognizer can reject XCUITest's shortest taps.
        control.press(forDuration: 0.15)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", visible ? "1" : "0"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, file: file, line: line)
        recordTaskSwitchInteraction(row: row, selected: control, phase: "after", app: app)
    }
}
