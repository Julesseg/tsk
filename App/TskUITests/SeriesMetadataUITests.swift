import XCTest

@MainActor
final class SeriesMetadataUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testSeriesPreviewCanBeCancelledOrConfirmed() throws {
        let path = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TaskwarriorRecurringFixture", withExtension: "json"))
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1799000000"
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try Data(contentsOf: path), as: UTF8.self)
        app.launch()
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
