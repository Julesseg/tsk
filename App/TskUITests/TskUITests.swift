import XCTest

@MainActor
final class TskUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testCaptureReviewCancelSaveAndRelaunch() async throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        let records = [
            ["id": "A1050000-0000-0000-0000-000000000001", "attributes": [["key": "description", "value": "Deadline orphan"], ["key": "status", "value": "pending"], ["key": "due", "value": "1792144800"]]],
            ["id": "A1050000-0000-0000-0000-000000000002", "attributes": [["key": "description", "value": "Project backlog"], ["key": "status", "value": "pending"], ["key": "project", "value": "Work"]]],
            ["id": "A1050000-0000-0000-0000-000000000003", "attributes": [["key": "description", "value": "Project scheduled"], ["key": "status", "value": "pending"], ["key": "project", "value": "Work"], ["key": "scheduled", "value": "1792144800"]]]
        ]
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.buttons["workspace-views"].exists)
        let menu = app.buttons["workspace-menu"]
        let captureButton = app.buttons["new-task"]
        let pill = app.buttons["planner-date-pill"]
        XCTAssertTrue(menu.exists && pill.exists)
        for button in [menu, captureButton] {
            XCTAssertEqual(button.frame.width, pill.frame.height, accuracy: 1)
            XCTAssertEqual(button.frame.height, pill.frame.height, accuracy: 1)
            XCTAssertEqual(button.frame.midY, pill.frame.midY, accuracy: 1)
        }
        XCTAssertLessThan(menu.frame.maxX, pill.frame.minX)
        XCTAssertGreaterThan(captureButton.frame.minX, pill.frame.maxX)
        XCTAssertEqual(menu.frame.minX, app.frame.maxX - captureButton.frame.maxX, accuracy: 1)
        screenshot("Workspace menu and capture flank the date pill", app: app)
        menu.tap()
        XCTAssertTrue(app.buttons["Inbox"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Projects"].exists)
        screenshot("Workspace destinations in the bottom menu", app: app)
        app.buttons["Planner"].tap()
        app.buttons["New task"].tap()
        let description = app.descendants(matching: .any).matching(identifier: "task-description").firstMatch
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(menu.exists)
        XCTAssertFalse(captureButton.exists)
        XCTAssertFalse(app.buttons["Cancel"].exists)
        let captureCell = app.cells.containing(.any, identifier: "task-description").firstMatch
        XCTAssertGreaterThanOrEqual(captureCell.frame.minY, app.navigationBars.firstMatch.frame.maxY, "The draft card must stay below the navigation header")
        XCTAssertEqual(app.staticTexts["workspace-title-text"].label, "Today")
        dismissTaskRowKeyboard(app)
        XCTAssertTrue(captureButton.waitForExistence(timeout: 5))
        closeTaskRow(app)
        XCTAssertTrue(description.waitForNonExistence(timeout: 5))
        let today = try XCTUnwrap(pill.value as? String)
        XCTAssertGreaterThan(pill.frame.width, app.frame.width * 0.5)
        XCTAssertFalse(pill.frame.intersects(app.buttons["New task"].frame))
        pill.tap()
        XCTAssertTrue(app.otherElements["planner-month-calendar"].waitForExistence(timeout: 5))
        XCTAssertTrue(menu.isHittable && captureButton.isHittable)
        screenshot("The native sheet expands with its workspace controls", app: app)
        tapTaskControl(app.buttons["planner-date-" + today], app: app)
        XCTAssertTrue(app.otherElements["planner-month-calendar"].waitForNonExistence(timeout: 5))
        pill.swipeLeft()
        let changedDay = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != nil AND value != %@", today), object: pill)
        XCTAssertEqual(XCTWaiter.wait(for: [changedDay], timeout: 5), .completed)
        XCTAssertNotEqual(pill.value as? String, today)
        let capturedDay = Date(timeIntervalSince1970: try XCTUnwrap(Double(try XCTUnwrap(pill.value as? String))))
        let list = app.collectionViews["task-list"]
        let background = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: list.frame.midX, dy: list.frame.minY + min(300, list.frame.height / 2)))
        background.press(forDuration: 0.05, thenDragTo: background.withOffset(CGVector(dx: 220, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0)
        assertPlannerDay(today, app: app)
        pill.swipeLeft()
        assertPlannerDay(String(Int(capturedDay.timeIntervalSince1970)), app: app)
        screenshot("Day paging from pill and background", app: app)
        let scheduledValue = capturedDay.formatted(date: .abbreviated, time: .omitted)
        app.buttons["New task"].tap()
        let reviewedDescription = app.descendants(matching: .any)["task-description"].firstMatch
        XCTAssertTrue(reviewedDescription.waitForExistence(timeout: 5))
        reviewedDescription.typeText("Buy milk from the market")
        dismissTaskRowKeyboard(app)
        XCTAssertGreaterThanOrEqual(captureCell.frame.minY, app.navigationBars.firstMatch.frame.maxY, "Hiding the keyboard must keep the draft below the navigation header")
        tapTaskControl(app.buttons["New task"], app: app)
        XCTAssertEqual(reviewedDescription.value as? String, "Buy milk from the market")
        XCTAssertEqual(app.buttons["row-project"].value as? String, "Not set")
        XCTAssertEqual(app.buttons["row-scheduled"].value as? String, scheduledValue)
        openTaskRowParameter("scheduled", app: app)
        XCTAssertEqual(app.switches["scheduled-has-time"].firstMatch.value as? String, "0")
        screenshot("Browsed day capture is untimed with no project", app: app)
        app.buttons["close-row-parameter"].tap()
        tapTaskControl(app.buttons["row-priority"], app: app)
        XCTAssertEqual(app.buttons["row-priority"].value as? String, "Low")
        reviewedDescription.tap()
        pressCaptureReturn(app)
        assertFreshCaptureTitle(reviewedDescription, app: app)
        XCTAssertEqual(app.buttons["row-priority"].value as? String, "None")
        XCTAssertEqual(app.buttons["row-scheduled"].value as? String, scheduledValue)
        screenshot("Fresh draft on the same day after Return", app: app)
        reviewedDescription.typeText("Pick up bread")
        XCTAssertEqual(reviewedDescription.value as? String, "Pick up bread")
        pressCaptureReturn(app)
        assertFreshCaptureTitle(reviewedDescription, app: app)
        pressCaptureReturn(app)
        XCTAssertTrue(reviewedDescription.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(taskRow(named: "Buy milk from the market", app: app).waitForExistence(timeout: 10))
        XCTAssertTrue(taskRow(named: "Pick up bread", app: app).exists)
        screenshot("Tasks saved on browsed day", app: app)
        openWorkspaceView("Inbox", app: app)
        XCTAssertTrue(taskRow(named: "Deadline orphan", app: app).waitForExistence(timeout: 10))
        XCTAssertFalse(taskRow(named: "Buy milk from the market", app: app).exists)
        XCTAssertFalse(taskRow(named: "Project backlog", app: app).exists)
        XCTAssertFalse(taskRow(named: "Project scheduled", app: app).exists)
        screenshot("Inbox keeps Deadline-only orphan", app: app)
        try capture("Inbox capture", project: "Not set", scheduled: "Not set", app: app)
        openWorkspaceView("Projects", app: app)
        app.buttons["project-Work"].tap()
        XCTAssertTrue(taskRow(named: "Project backlog", app: app).waitForExistence(timeout: 10))
        XCTAssertTrue(taskRow(named: "Project scheduled", app: app).exists)
        screenshot("Project includes scheduled and unscheduled work", app: app)
        try capture("Project capture", project: "Work", scheduled: "Not set", app: app)
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "TSK_TEST_RECORDED_RECURRENCE")
        app.launch()
        let relaunchedPill = app.buttons.matching(identifier: "planner-date-pill").firstMatch
        XCTAssertTrue(relaunchedPill.waitForExistence(timeout: 10))
        assertPlannerDay(today, app: app)
        relaunchedPill.swipeLeft()
        assertPlannerDay(String(Int(capturedDay.timeIntervalSince1970)), app: app)
        for (name, project, scheduled) in [("Buy milk from the market", "Not set", scheduledValue), ("Inbox capture", "Not set", "Not set"), ("Project capture", "Work", "Not set")] {
            if name == "Inbox capture" { openWorkspaceView("Inbox", app: app) }
            if name == "Project capture" {
                openWorkspaceView("Projects", app: app)
                app.buttons["project-Work"].tap()
            }
            let row = taskRow(named: name, app: app)
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.tap()
            XCTAssertTrue(app.buttons["row-project"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["row-project"].value as? String, project)
            XCTAssertEqual(app.buttons["row-scheduled"].value as? String, scheduled)
            screenshot("Durable " + name, app: app)
            closeTaskRow(app)
            XCTAssertTrue(app.textFields["task-description"].waitForNonExistence(timeout: 5))
        }
        screenshot("Tasks after relaunch", app: app)
        openWorkspaceView("Today", app: app)
        assertPlannerDay(today, app: app)
        app.buttons["planner-date-pill"].swipeLeft()
        assertPlannerDay(String(Int(capturedDay.timeIntervalSince1970)), app: app)
        expandTaskRow(taskRow(named: "Buy milk from the market", app: app), app: app)
        let savedDescription = app.textFields["task-description"]
        XCTAssertTrue(savedDescription.waitForExistence(timeout: 5))
        XCTAssertEqual(savedDescription.value as? String, "Buy milk from the market")
        XCTAssertFalse(app.staticTexts["Identity"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "raw-attribute-")).firstMatch.exists)
        screenshot("Saved task expanded in Today", app: app)
        app.terminate()
        let saved = try await storedTasks(app, checkpoint: "saved")
        XCTAssertEqual(saved.count, 7, "Only the three seeded and four saved tasks persist")
        let attributes = try XCTUnwrap(saved.values.first { $0["description"] == "Buy milk from the market" })
        XCTAssertEqual(attributes["scheduled"], String(Int(capturedDay.timeIntervalSince1970)))
        XCTAssertEqual(attributes["priority"], "L")
        let next = try XCTUnwrap(saved.values.first { $0["description"] == "Pick up bread" })
        XCTAssertEqual(next["scheduled"], attributes["scheduled"])
        XCTAssertNil(next["priority"])
        XCTAssertEqual(saved.values.first { $0["description"] == "Project capture" }?["project"], "Work")
        let inbox = try XCTUnwrap(saved.values.first { $0["description"] == "Inbox capture" })
        XCTAssertNil(inbox["scheduled"])
        XCTAssertTrue(inbox["project"]?.isEmpty ?? true)
        XCTAssertEqual(attributes["description"], "Buy milk from the market")
        XCTAssertEqual(attributes["status"], "pending")
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 10))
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

    private func capture(_ title: String, project: String, scheduled: String, app: XCUIApplication) throws {
        app.buttons["New task"].tap()
        let description = app.textFields["task-description"]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        description.typeText(title)
        dismissTaskRowKeyboard(app)
        XCTAssertEqual(app.buttons["row-project"].value as? String, project)
        XCTAssertEqual(app.buttons["row-scheduled"].value as? String, scheduled)
        screenshot(title + " defaults", app: app)
        closeTaskRow(app)
        XCTAssertTrue(description.waitForNonExistence(timeout: 5))
        XCTAssertTrue(taskRow(named: title, app: app).waitForExistence(timeout: 10))
    }

    private func screenshot(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
