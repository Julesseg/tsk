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
        let carriedTime = day.addingTimeInterval(-82800).timeIntervalSince1970
        let ids = (1...6).map { String(format: "A1060000-0000-0000-0000-%012d", $0) }
        let fixtures: [(description: String, entry: Int, scheduled: TimeInterval?, deadline: Int?)] = [
            ("Carried work", 100, carriedTime, nil),
            ("Drag this task", 204, day.timeIntervalSince1970, 1792400000),
            ("Untimed neighbor", 203, day.timeIntervalSince1970, nil),
            ("Timed neighbor", 202, day.addingTimeInterval(3600).timeIntervalSince1970, nil),
            ("Deadline fallback", 201, nil, 1792160000),
            ("Untimed spacer", 205, day.timeIntervalSince1970, nil)
        ]
        let records: [[String: Any]] = zip(ids, fixtures).map { id, fixture in
            var attributes = ["status": "pending", "description": fixture.description, "project": "Drag", "entry": String(fixture.entry)]
            attributes["scheduled"] = fixture.scheduled.map { String(Int($0)) }
            attributes["due"] = fixture.deadline.map { String($0) }
            return ["id": id, "attributes": attributes.map { ["key": $0.key, "value": $0.value] }]
        }
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20))
        openWorkspaceView("Today", app: app)
        let moving = app.buttons["task-" + ids[1]]
        let untimed = app.buttons["task-" + ids[2]]
        let fallback = app.buttons["task-" + ids[4]]
        let spacer = app.buttons["task-" + ids[5]]
        XCTAssertTrue(moving.waitForExistence(timeout: 10))
        XCTAssertLessThan(fallback.frame.midY, spacer.frame.midY)
        XCTAssertLessThan(spacer.frame.midY, moving.frame.midY)
        touchScheduledSlot(ids[1], app: app)
        touchScheduledSlot(ids[2], app: app)
        let selection = app.buttons["task-selection-apply"]
        XCTAssertEqual(selection.label, "2 selected")
        drag(moving, to: fallback, verticalFraction: 0.25, app: app)
        assertDragProof(app, lastCrossed: ids[4], draggedIDs: [ids[1], ids[2]])
        XCTAssertLessThan(fallback.frame.midY, moving.frame.midY)
        XCTAssertLessThan(moving.frame.midY, untimed.frame.midY)
        XCTAssertEqual(selection.label, "2 selected")
        app.buttons["cancel-task-selection"].tap()

        let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "calendar-event-", "Design review with the product team")).firstMatch
        XCTAssertTrue(event.exists)
        drag(moving, to: event, verticalFraction: 0.5, app: app)
        assertDragProof(app, lastCrossed: "event:" + String(event.identifier.dropFirst("calendar-event-".count)))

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

    private func assertDragProof(_ app: XCUIApplication, lastCrossed: String, draggedIDs: [String]? = nil) {
        let list = app.collectionViews["task-list"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let value = list.value as? String, let data = value.data(using: .utf8),
                  let proof = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return (proof["crossed"] as? [String])?.last == lastCrossed && proof["drops"] as? Int == 1
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, "Native crossing/drop receipt: " + String(describing: list.value))
        let data = Data((list.value as? String ?? "{}").utf8)
        let proof = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let draggedIDs {
            XCTAssertEqual(proof?["draggedIDs"] as? [String], draggedIDs)
            XCTAssertEqual(proof?["nativeItems"] as? Int, draggedIDs.count)
        }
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
