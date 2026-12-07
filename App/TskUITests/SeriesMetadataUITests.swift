import XCTest

@MainActor
final class SeriesMetadataUITests: XCTestCase {
    private let earlier = "5C5C49C4-3D38-4E53-A3D1-7089BE80CD22"
    private let selected = "3E107402-A498-41E6-BD70-DA1DBDBBF96F"
    private let later = "317F6B43-21B9-477D-86DE-920100159891"

    override func setUpWithError() throws { continueAfterFailure = false }

    func testSeriesPreviewCanBeCancelledOrConfirmed() throws {
        let app = try launchSeries()
        openTemplate("41A5A3F5-6F61-4D10-9D31-16264AEBF960", app: app)
        XCTAssertTrue(app.buttons["edit-series-metadata"].waitForExistence(timeout: 10))
        app.buttons["edit-series-metadata"].tap()
        changeDescription(to: "Revised series metadata", app: app)
        app.buttons["preview-series-metadata"].tap()
        XCTAssertTrue(app.buttons["save-series-metadata"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["edit-series-metadata"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["series-template-description"].label, "Generated weekly")
        app.buttons["edit-series-metadata"].tap()
        changeDescription(to: "Revised series metadata", app: app)
        app.buttons["preview-series-metadata"].tap()
        let count = app.staticTexts["series-preview-count"]
        XCTAssertTrue(revealTaskElement(count, in: "series-metadata-form", app: app))
        XCTAssertEqual(count.label, "2 future unfinished occurrences")
        app.buttons["save-series-metadata"].tap()
        XCTAssertTrue(app.collectionViews["series-metadata-form"].waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.buttons["edit-series-metadata"].exists)
        XCTAssertEqual(app.staticTexts["series-template-description"].label, "Revised series metadata")
    }

    func testOccurrenceRowPromptsForOrdinaryEditsButNotScheduledAlone() throws {
        let app = try launchSeries(animations: true)
        selectAllTasks(app)
        let alert = app.alerts["Save occurrence edits"]
        let editor = app.scrollViews["task-row-editor"]
        let plannerSheet = app.scrollViews["planner-sheet-content"]

        expandOccurrence(earlier, app: app)
        openTaskRowParameter("scheduled", app: app)
        app.buttons["remove-scheduled"].tap()
        closeTaskRow(app)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        XCTAssertFalse(alert.exists)

        expandOccurrence(selected, app: app)
        XCTAssertTrue(plannerSheet.waitForExistence(timeout: 5))
        let priority = app.buttons["row-priority"]
        tapTaskControl(priority, app: app)
        closeTaskRow(app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(plannerSheet.exists)
        capture("Occurrence scope", app: app)
        alert.buttons["Only this occurrence"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        XCTAssertTrue(plannerSheet.waitForExistence(timeout: 5))
        expandOccurrence(later, app: app)
        XCTAssertEqual(priority.value as? String, "None")
        let laterScheduled = try XCTUnwrap(app.buttons["row-scheduled"].value as? String)
        closeTaskRow(app)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))

        expandOccurrence(selected, app: app)
        XCTAssertEqual(priority.value as? String, "Low")
        tapTaskControl(priority, app: app)
        openTaskRowParameter("scheduled", app: app)
        app.buttons["remove-scheduled"].tap()
        closeTaskRow(app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertFalse(plannerSheet.exists)
        alert.buttons["This and following occurrences"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        expandOccurrence(later, app: app)
        XCTAssertEqual(priority.value as? String, "Medium")
        XCTAssertEqual(app.buttons["row-scheduled"].value as? String, laterScheduled)
        closeTaskRow(app)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        expandOccurrence(selected, app: app)
        XCTAssertEqual(priority.value as? String, "Medium")
        XCTAssertEqual(app.buttons["row-scheduled"].value as? String, "Not set")
    }

    func testOccurrenceRepeatControlPreviewsUpcomingDatesBeforeApplying() throws {
        let app = try launchSeries(animations: true)
        selectAllTasks(app)
        expandOccurrence(earlier, app: app)
        let repeatControl = app.buttons["row-repeat"]
        XCTAssertEqual(repeatControl.value as? String, "weekly")
        capture("Expanded occurrence", app: app)
        tapTaskControl(repeatControl, app: app)
        let picker = app.descendants(matching: .any)["row-parameter-picker"].firstMatch
        let custom = app.textFields["row-repeat-custom-input"]
        let confirm = app.buttons["save-series-transition"]
        let dates = app.staticTexts["row-repeat-upcoming"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(confirm.label, "Apply frequency")
        XCTAssertFalse(app.descendants(matching: .any)["transition-zone"].exists)
        XCTAssertFalse(custom.exists)
        for rule in ["daily", "weekdays", "weekly", "monthly", "yearly", "custom"] {
            XCTAssertTrue(app.buttons["row-repeat-choice-" + rule].exists)
        }
        XCTAssertFalse(app.buttons["preview-series-transition"].exists)
        XCTAssertTrue(dates.waitForExistence(timeout: 5))
        let weeklyDates = dates.label
        XCTAssertEqual(weeklyDates.components(separatedBy: " · ").count, 4)
        XCTAssertFalse(confirm.isEnabled)
        capture("Frequency editor", app: app)
        tapTaskControl(app.buttons["row-repeat-choice-daily"], app: app)
        let updatedDates = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            dates.exists && dates.label != weeklyDates && confirm.isEnabled
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [updatedDates], timeout: 5), .completed)
        tapTaskControl(app.buttons["row-repeat-choice-custom"], app: app)
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        capture("Custom frequency", app: app)
        focusTaskText(custom, app: app)
        custom.typeText("2weeks!")
        XCTAssertTrue(app.staticTexts["row-repeat-invalid"].waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        XCTAssertFalse(dates.exists)
        capture("Invalid frequency", app: app)
        custom.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(custom.value as? String, "2weeks")
        XCTAssertTrue(dates.waitForExistence(timeout: 5))
        XCTAssertEqual(dates.label.components(separatedBy: " · ").count, 4)
        capture("Frequency date preview", app: app)
        tapTaskControl(confirm, app: app)
        XCTAssertTrue(picker.waitForNonExistence(timeout: 10))
        closeTaskRow(app)
        XCTAssertTrue(app.scrollViews["task-row-editor"].waitForNonExistence(timeout: 10))
        expandOccurrence(selected, app: app)
        XCTAssertEqual(app.buttons["row-repeat"].value as? String, "2weeks")
    }

    func testPlannerGhostEditsTemplateAndUsesTheSeriesFrequencyControl() throws {
        let app = taskTestApplication()
        let template = "A0000000-0000-0000-0000-000000000001"
        let child = "A0000000-0000-0000-0000-000000000002"
        let neighbor = "A0000000-0000-0000-0000-000000000003"
        let clock = Date(timeIntervalSince1970: 1796637600)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: clock)
        func day(_ offset: Int) throws -> Date { try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: today)) }
        func raw(_ date: Date) -> String { String(Int(date.timeIntervalSince1970)) }
        let scheduled = try day(1)
        let due = try day(2).addingTimeInterval(43200)
        let ghostDay = try day(8)
        let ghostDue = due.addingTimeInterval(604800)
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = raw(clock)
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        try seedTaskRecords([
            template: ["status": "recurring", "description": "Water plants", "due": raw(due), "scheduled": raw(scheduled), "recur": "weekly", "mask": "-"],
            child: ["status": "pending", "description": "Water plants", "due": raw(due), "scheduled": raw(scheduled), "parent": template, "imask": "0"],
            neighbor: ["status": "pending", "description": "Check the mail", "scheduled": raw(ghostDay)]
        ], in: app)
        app.launch()
        assertTodayTaskList(app)

        func browse(_ date: Date) {
            tapTaskControl(app.buttons["planner-date-pill"], app: app)
            tapTaskControl(app.buttons["planner-date-" + raw(date)], app: app)
            assertPlannerDay(raw(date), app: app)
        }

        browse(ghostDay)
        let ghostID = "ghost-1-" + template
        let ghost = app.buttons[ghostID]
        XCTAssertTrue(ghost.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)[ghostID + "-repeat-icon"].firstMatch.exists)
        XCTAssertFalse(app.buttons["complete-task-row-" + template].exists)
        capture("Planner ghost collapsed", app: app)
        expandTaskRow(ghost, app: app)
        XCTAssertEqual(app.buttons["row-scheduled"].value as? String, ghostDay.formatted(date: .abbreviated, time: .omitted))
        XCTAssertEqual(app.buttons["row-deadline"].value as? String, ghostDue.formatted(date: .abbreviated, time: .shortened))
        let repeatControl = app.buttons["row-repeat"]
        XCTAssertEqual(repeatControl.value as? String, "weekly")
        capture("Planner ghost expanded", app: app)
        let priority = app.buttons["row-priority"]
        tapTaskControl(priority, app: app)
        closeTaskRow(app)
        XCTAssertTrue(ghost.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts["Save occurrence edits"].exists)
        expandTaskRow(ghost, app: app)
        XCTAssertEqual(priority.value as? String, "Low")

        tapTaskControl(repeatControl, app: app)
        tapTaskControl(app.buttons["row-repeat-choice-daily"], app: app)
        let confirm = app.buttons["save-series-transition"]
        let preview = app.staticTexts["row-repeat-upcoming"]
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        capture("Planner ghost frequency", app: app)
        tapTaskControl(confirm, app: app)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 10))
        let dailyGhost = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ghost-7-")).firstMatch
        XCTAssertTrue(dailyGhost.waitForExistence(timeout: 10))
        expandTaskRow(dailyGhost, app: app)
        XCTAssertEqual(repeatControl.value as? String, "daily")
        XCTAssertEqual(priority.value as? String, "Low")
        closeTaskRow(app)
        XCTAssertTrue(dailyGhost.waitForExistence(timeout: 10))
        browse(scheduled)
        expandOccurrence(child, app: app)
        XCTAssertEqual(repeatControl.value as? String, "daily")
        XCTAssertEqual(priority.value as? String, "None")
    }

    private func launchSeries(animations: Bool = false) throws -> XCUIApplication {
        let path = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TaskwarriorRecurringFixture", withExtension: "json"))
        let app = taskTestApplication()
        if animations { app.launchEnvironment["TSK_UI_DISABLE_ANIMATIONS"] = nil }
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1799000000"
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try Data(contentsOf: path), as: UTF8.self)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20), app.debugDescription)
        return app
    }

    private func expandOccurrence(_ id: String, app: XCUIApplication) {
        let row = app.buttons["task-" + id]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        expandTaskRow(row, app: app)
    }

    private func capture(_ state: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = state
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openTemplate(_ id: String, app: XCUIApplication) {
        openWorkspaceSetting("recurring-templates", app: app)
        let row = app.buttons["recurring-template-" + id]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
    }

    private func changeDescription(to description: String, app: XCUIApplication) {
        let field = app.descendants(matching: .any)["series-description"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        replaceTaskText(field, with: description)
        hideKeyboard(app)
    }

    private func hideKeyboard(_ app: XCUIApplication) {
        if app.buttons["dismiss-series-keyboard"].exists { tapTaskControl(app.buttons["dismiss-series-keyboard"], app: app) }
    }
}
