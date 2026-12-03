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

        expandOccurrence(earlier, app: app)
        openTaskRowParameter("scheduled", app: app)
        app.buttons["remove-scheduled"].tap()
        closeTaskRow(app)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        XCTAssertFalse(alert.exists)

        expandOccurrence(selected, app: app)
        let priority = app.buttons["row-priority"]
        tapTaskControl(priority, app: app)
        closeTaskRow(app)
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        capture("Occurrence scope", app: app)
        alert.buttons["Only this occurrence"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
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
        let form = app.collectionViews["series-transition-form"]
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["transition-effective"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["transition-has-until"].exists)
        capture("Frequency editor", app: app)
        let daily = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Daily")).firstMatch
        tapTaskControlAtCenter(daily, app: app)
        tapTaskControl(app.buttons["preview-series-transition"], app: app)
        let date = app.staticTexts["transition-preview-first-due"]
        XCTAssertTrue(revealTaskElement(date, in: "series-transition-form", app: app))
        XCTAssertTrue(date.label.hasPrefix("First due:"))
        capture("Frequency date preview", app: app)
        app.buttons["save-series-transition"].tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10))
        closeTaskRow(app)
        XCTAssertTrue(app.scrollViews["task-row-editor"].waitForNonExistence(timeout: 10))
        expandOccurrence(selected, app: app)
        XCTAssertEqual(app.buttons["row-repeat"].value as? String, "daily")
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
