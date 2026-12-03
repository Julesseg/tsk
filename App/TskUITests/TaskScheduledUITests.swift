import XCTest

@MainActor
final class TaskScheduledUITests: XCTestCase {
    private let taskID = "A6400000-0000-0000-0000-000000000001"

    override func setUpWithError() throws { continueAfterFailure = false }

    func testNativeDragMovesSelectedRowsAndSchedulesTaskOnEvent() throws {
        let app = taskTestApplication()
        app.launchArguments += ["-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "populated"
        app.launchEnvironment.removeValue(forKey: "TSK_UI_DISABLE_ANIMATIONS")
        app.launchEnvironment["TSK_TEST_NATIVE_DRAG"] = "1"
        app.launchEnvironment["TSK_UI_ISOLATED_SIMULATOR"] = "1"
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1792144800))
        let first = "A1060000-0000-0000-0000-000000000001"
        let second = "A1060000-0000-0000-0000-000000000002"
        let target = "A1060000-0000-0000-0000-000000000003"
        let scheduledDay = String(Int(day.timeIntervalSince1970))
        try seedTaskRecords([
            first: ["description": "First selected task", "status": "pending", "scheduled": scheduledDay, "entry": "3"],
            second: ["description": "Second selected task", "status": "pending", "scheduled": scheduledDay, "entry": "2"],
            target: ["description": "Drop neighbor", "status": "pending", "scheduled": scheduledDay, "entry": "1"]
        ], in: app)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20))
        openWorkspaceView("Today", app: app)
        let moving = app.buttons["task-" + first]
        let partner = app.buttons["task-" + second]
        let neighbor = app.buttons["task-" + target]
        XCTAssertTrue(moving.waitForExistence(timeout: 10))
        XCTAssertLessThan(moving.frame.midY, partner.frame.midY)
        XCTAssertLessThan(partner.frame.midY, neighbor.frame.midY)
        touchScheduledSlot(first, app: app)
        touchScheduledSlot(second, app: app)
        let selection = app.buttons["task-selection-apply"]
        XCTAssertEqual(selection.label, "2 selected")
        drag(moving, to: neighbor, verticalFraction: 1.5, app: app)
        assertDragProof(app, lastCrossed: target, draggedIDs: [first, second])
        XCTAssertLessThan(neighbor.frame.midY, moving.frame.midY)
        XCTAssertLessThan(moving.frame.midY, partner.frame.midY)
        XCTAssertEqual(selection.label, "2 selected")
        app.buttons["cancel-task-selection"].tap()

        let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "calendar-event-", "Design review with the product team")).firstMatch
        XCTAssertTrue(event.exists)
        drag(moving, to: event, verticalFraction: 0.5, app: app)
        assertDragProof(app, lastCrossed: "event:" + String(event.identifier.dropFirst("calendar-event-".count)), draggedIDs: [first])

        moving.tap()
        let scheduled = app.buttons["row-scheduled"]
        XCTAssertTrue(scheduled.waitForExistence(timeout: 5))
        let eventStart = day.addingTimeInterval(36_000)
        XCTAssertEqual(scheduled.value as? String, eventStart.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "en_US"))))
    }

    private func drag(_ source: XCUIElement, to destination: XCUIElement, verticalFraction: CGFloat, app: XCUIApplication) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = source.frame
        let to = destination.frame
        let start = origin.withOffset(CGVector(dx: from.midX, dy: from.midY))
        let end = origin.withOffset(CGVector(dx: to.midX, dy: to.minY + to.height * verticalFraction))
        start.press(forDuration: 2, thenDragTo: end, withVelocity: 50, thenHoldForDuration: 2)
    }

    private func assertDragProof(_ app: XCUIApplication, lastCrossed: String, draggedIDs: [String]) {
        let list = app.collectionViews["task-list"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let value = list.value as? String, let data = value.data(using: .utf8),
                  let proof = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return proof["phase"] as? String == "dropped" && proof["draggedIDs"] as? [String] == draggedIDs
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, "Native crossing/drop receipt: " + String(describing: list.value))
        let data = Data((list.value as? String ?? "{}").utf8)
        let proof = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        XCTAssertEqual((proof?["crossed"] as? [String])?.last, lastCrossed)
        XCTAssertEqual(proof?["drops"] as? Int, 1)
        XCTAssertEqual(proof?["nativeItems"] as? Int, draggedIDs.count)
        XCTAssertEqual(proof?["nativeSessions"] as? Int, 1)
        XCTAssertEqual(proof?["lifted"] as? Bool, true)
        XCTAssertEqual(proof?["originalsRetainedDuringCrossing"] as? Bool, true)
        XCTAssertFalse((proof?["displaced"] as? [String] ?? []).isEmpty, "Neighbors must move while the native drag is active")
    }

    func testUntimedMidnightBecomesTimedAndSurvivesReopening() async throws {
        let app = taskTestApplication()
        let now = Date(timeIntervalSince1970: 1792144800)
        let midnight = String(Int(Calendar.current.startOfDay(for: now).timeIntervalSince1970))
        app.launchEnvironment["TSK_TEST_NOW"] = String(Int(now.timeIntervalSince1970))
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        try seedTaskRecords([taskID: ["description": "Midnight task", "status": "pending", "scheduled": midnight]], in: app)
        app.launch()

        let row = app.buttons["task-" + taskID]
        let toggle = app.switches["scheduled-has-time"].firstMatch
        expandTaskRow(row, app: app)
        openTaskRowParameter("scheduled", app: app)
        XCTAssertEqual(toggle.value as? String, "0")
        setDatePickerTime(true, toggle: toggle)
        app.buttons["close-row-parameter"].tap()
        closeTaskRow(app)
        XCTAssertTrue(app.textFields["task-description"].waitForNonExistence(timeout: 10))
        app.terminate()
        let saved = try await storedTasks(app, checkpoint: "saved")
        XCTAssertEqual(saved[taskID]?["scheduled"], midnight)
        XCTAssertEqual(saved[taskID]?["tsk_scheduled_precision"], "v1:\(midnight):timed")

        app.launchEnvironment.removeValue(forKey: "TSK_TEST_RECORDED_RECURRENCE")
        app.launch()
        expandTaskRow(row, app: app)
        openTaskRowParameter("scheduled", app: app)
        XCTAssertEqual(toggle.value as? String, "1")
    }
}
