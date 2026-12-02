import XCTest

@MainActor
final class TskUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testCaptureReturnSavesOneTaskForBrowsedDay() async throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        let seedID = UUID().uuidString
        try seedTaskRecords([seedID: ["description": "Already scheduled", "status": "pending", "scheduled": "1792144800"]], in: app)
        app.launch()
        let list = app.collectionViews["task-list"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let today = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1792144800))
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        let day = String(Int(tomorrow.timeIntervalSince1970))
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        assertPlannerDay(day, app: app)

        app.buttons["New task"].tap()
        let title = app.textFields["task-description"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.typeText("Buy milk")
        pressCaptureReturn(app)
        assertFreshCaptureTitle(title, app: app)
        pressCaptureReturn(app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(taskRow(named: "Buy milk", app: app).waitForExistence(timeout: 5))
        let saved = try await storedTasks(app, checkpoint: "saved")
        let added = saved.filter { $0.key != seedID }
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added.first?.value["description"], "Buy milk")
        XCTAssertEqual(added.first?.value["scheduled"], day)
    }

    private func pressCaptureReturn(_ app: XCUIApplication) {
        let key = app.keyboards.firstMatch.buttons["Return"]
        XCTAssertTrue(key.waitForExistence(timeout: 5))
        key.tap()
    }

    private func assertFreshCaptureTitle(_ title: XCUIElement, app: XCUIApplication) {
        let blank = NSPredicate(format: "exists == true AND (value == nil OR value == '' OR value == %@)", title.placeholderValue ?? "What needs to be done?")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: blank, object: title)], timeout: 5), .completed)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }
}
