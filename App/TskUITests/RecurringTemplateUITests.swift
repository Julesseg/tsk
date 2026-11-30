import XCTest

@MainActor
final class RecurringTemplateUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testRecurringTemplateValidationCreationInspectionAndPersistentReopen() {
        let app = launch()
        openTemplates(app)
        XCTAssertTrue(app.staticTexts["No recurring templates"].waitForExistence(timeout: 10))
        capture("Recurring templates waiting for external generation", app)
        app.buttons["new-recurring-template"].tap()
        XCTAssertTrue(app.buttons["save-recurring-template"].waitForExistence(timeout: 5))
        app.buttons["save-recurring-template"].tap()
        XCTAssertTrue(app.staticTexts["recurring-error"].waitForExistence(timeout: 5))
        capture("Recurring template requires a description", app)
        let description = app.textFields["recurring-description"].exists ? app.textFields["recurring-description"] : app.textViews["recurring-description"]
        XCTAssertTrue(revealTaskElement(description, in: "recurring-editor-form", app: app))
        description.tap()
        description.typeText("Review recurring work")
        hideKeyboard("dismiss-recurring-keyboard", app: app)
        let rule = app.textFields["recurring-rule"]
        XCTAssertTrue(revealTaskElement(rule, in: "recurring-editor-form", app: app))
        rule.tap()
        rule.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "0d")
        hideKeyboard("dismiss-recurring-keyboard", app: app)
        app.buttons["save-recurring-template"].tap()
        XCTAssertTrue(app.staticTexts["recurring-error"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["recurring-error"].label.contains("positive Taskwarrior recurrence"))
        capture("Nonprogressing recurrence is rejected", app)
        XCTAssertTrue(revealTaskElement(rule, in: "recurring-editor-form", app: app))
        rule.tap()
        rule.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "weekly")
        hideKeyboard("dismiss-recurring-keyboard", app: app)
        app.buttons["save-recurring-template"].tap()
        XCTAssertTrue(waitForTaskSave(app, row: app.staticTexts["series-template-description"], timeout: 15, editorID: "recurring-editor-form"))
        XCTAssertEqual(app.staticTexts["series-template-description"].label, "Review recurring work")
        XCTAssertTrue(revealTaskElement(app.staticTexts["external-generation-explanation"], in: "series-template-form", app: app))
        XCTAssertTrue(app.buttons["edit-series-metadata"].exists)
        capture("Saved recurring template with explicit generator dependency", app)
        app.terminate()
        app.launch()
        selectAllTasks(app)
        XCTAssertTrue(app.staticTexts["No unfinished tasks"].waitForExistence(timeout: 10))
        XCTAssertFalse(taskRow(named: "Review recurring work", app: app).exists)
        openWorkspaceView("Inbox", app: app)
        tapTaskControl(app.buttons["workspace-settings"], app: app)
        let done = app.buttons["close-workspace-settings"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))

        tapTaskControl(app.buttons["calendar-display-settings"], app: app)
        XCTAssertTrue(app.collectionViews["calendar-display-settings-form"].waitForExistence(timeout: 10))
        tapBack(from: "Calendar", to: "Settings", app: app)
        XCTAssertTrue(done.isHittable)

        tapTaskControl(app.buttons["synchronization-settings"], app: app)
        XCTAssertTrue(app.collectionViews["sync-settings-form"].waitForExistence(timeout: 10))
        tapBack(from: "Synchronization", to: "Settings", app: app)
        XCTAssertTrue(done.isHittable)

        tapTaskControl(app.buttons["recurring-templates"], app: app)
        XCTAssertTrue(app.staticTexts["Review recurring work"].waitForExistence(timeout: 10))
        app.staticTexts["Review recurring work"].tap()
        XCTAssertTrue(revealTaskElement(app.staticTexts["external-generation-explanation"], in: "series-template-form", app: app))
        capture("Recurring template persists without app-generated occurrences", app)
        tapBack(from: "Series", to: "Recurring templates", app: app)
        XCTAssertTrue(app.collectionViews["recurring-template-list"].isHittable)
        tapBack(from: "Recurring templates", to: "Settings", app: app)

        tapTaskControl(done, app: app)
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["workspace-settings"].isHittable)
        XCTAssertEqual(app.staticTexts["workspace-title-text"].label, "Inbox")
    }

    private func launch() -> XCUIApplication {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 15))
        return app
    }

    private func openTemplates(_ app: XCUIApplication) {
        openWorkspaceSetting("recurring-templates", app: app)
        XCTAssertTrue(app.buttons["new-recurring-template"].waitForExistence(timeout: 10))
    }

    private func hideKeyboard(_ identifier: String, app: XCUIApplication) {
        let hide = app.buttons[identifier]
        guard hide.exists else { return }
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, app.frame.intersects(keyboard.frame), !keyboard.frame.isEmpty {
            tapTaskControlAtCenter(hide, app: app)
        } else {
            tapTaskControl(hide, app: app)
        }
        XCTAssertTrue(hide.waitForNonExistence(timeout: 5))
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
