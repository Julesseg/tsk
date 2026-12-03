import XCTest

@MainActor
final class RecurringTemplateUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testCreatingRecurringTemplateOpensItsDetail() {
        let app = launch()
        openTemplates(app)
        app.buttons["new-recurring-template"].tap()
        let description = app.textFields["recurring-description"].exists ? app.textFields["recurring-description"] : app.textViews["recurring-description"]
        XCTAssertTrue(revealTaskElement(description, in: "recurring-editor-form", app: app))
        description.tap()
        description.typeText("Review recurring work")
        hideKeyboard("dismiss-recurring-keyboard", app: app)
        app.buttons["save-recurring-template"].tap()
        XCTAssertTrue(waitForTaskSave(app, row: app.staticTexts["series-template-description"], timeout: 15, editorID: "recurring-editor-form"))
        XCTAssertEqual(app.staticTexts["series-template-description"].label, "Review recurring work")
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
}
