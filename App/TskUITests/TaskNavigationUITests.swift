import XCTest

@MainActor final class TaskNavigationUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testInstalledOpenTaskURLUsesFreshRecordExpandsContainingListAndReturnsWithColdMissingIdentity() throws {
        let app = fixture()
        app.launch()
        selectAllTasks(app)
        let row = taskRow(named: "Navigation task", app: app)
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        let id = String(row.identifier.dropFirst(5))
        app.buttons["back-from-task-action"].tap()
        XCTAssertTrue(app.buttons["planner-date-pill"].waitForExistence(timeout: 10))
        capture("Before external task navigation in Today", app)
        try sendTaskURL("tsk://find?description=Navigation%20task&status=unfinished")
        XCTAssertTrue(app.navigationBars["Find Tasks"].waitForExistence(timeout: 15))
        capture("Find results before Open Task navigation", app)
        try sendTaskURL("tsk://open-task?id=" + id)
        let title = app.textFields["task-description"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(title.value as? String, "Navigation task")
        XCTAssertTrue(taskRow(named: "Second task", app: app).exists)
        capture("After warm URL containing list with exactly one expanded task", app)
        replaceTaskText(title, with: "Fresh navigation task", app: app)
        app.buttons["back-from-task-action"].tap()
        XCTAssertTrue(app.buttons["planner-date-pill"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["workspace-title-text"].label, "Today")
        try sendTaskURL("tsk://open-task?id=" + id)
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertEqual(title.value as? String, "Fresh navigation task")
        capture("After warm URL freshly resolved task", app)
        app.buttons["back-from-task-action"].tap()
        selectDoneTasks(app)
        let completed = taskRow(named: "Completed navigation task", app: app)
        XCTAssertTrue(completed.waitForExistence(timeout: 10))
        let completedID = String(completed.identifier.dropFirst(5))
        try sendTaskURL("tsk://open-task?id=" + completedID)
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertEqual(title.value as? String, "Completed navigation task")
        capture("Completed task expanded in Done", app)
        app.terminate()
        try sendTaskURL("tsk://open-task?id=" + UUID().uuidString)
        XCTAssertTrue(app.alerts["Task action"].waitForExistence(timeout: 15))
        capture("Missing task identity reports clear error", app)
        app.alerts.buttons["OK"].tap()
        XCTAssertFalse(app.buttons["back-from-task-action"].exists)
    }

    func testInstalledOpenViewDestinationsAndCallbacksPreserveTheOriginatingProjectAndDraft() throws {
        let app = fixture()
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 15))
        for (argument, title) in [("today", "Today"), ("inbox", "Inbox"), ("projects", "Projects"), ("project&project=Work.Travel", "Work.Travel")] {
            try sendTaskURL("tsk://open-view?view=" + argument)
            XCTAssertTrue(app.buttons["back-from-task-action"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.navigationBars[title].exists)
            capture("Open view " + title, app)
            app.buttons["back-from-task-action"].tap()
            XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 10))
        }
        openWorkspaceView("Projects", app: app)
        tapTaskControl(app.buttons["project-Work.Travel"], app: app)
        let project = app.navigationBars["Work.Travel"]
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["back-from-task-action"].exists)
        tapTaskControl(taskRow(named: "Navigation task", app: app), app: app)
        let title = app.textFields["task-description"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        replaceTaskText(title, with: " ", app: app)
        capture("Before navigation invalid draft", app)
        let request = "tsk://open-view?view=done&x-success=tsk-action-fixture%3A%2F%2Fdone&x-error=tsk-action-fixture%3A%2F%2Ferror"
        let host = try sendTaskURL(request)
        let failure = try taskCallback(host, expectedTokens: [])
        XCTAssertEqual(failure["success"] as? Bool, false)
        let error = try XCTUnwrap(failure["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? String, "navigation_error")
        app.activate()
        XCTAssertEqual(title.value as? String, " ")
        XCTAssertTrue(project.exists)
        XCTAssertFalse(app.buttons["back-from-task-action"].exists)
        capture("After failed navigation draft retained", app)
        replaceTaskText(title, with: "Saved before Open View", app: app)
        try sendTaskURL(request)
        let success = try taskCallback(host, expectedTokens: [])
        XCTAssertEqual(success["navigated"] as? Bool, true)
        XCTAssertEqual(success["title"] as? String, "Done")
        app.activate()
        XCTAssertTrue(app.navigationBars["Done"].waitForExistence(timeout: 10))
        capture("Actual success callback follows Done navigation", app)
        app.buttons["back-from-task-action"].tap()
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        XCTAssertTrue(taskRow(named: "Saved before Open View", app: app).waitForExistence(timeout: 10))
    }

    private func fixture() -> XCUIApplication {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NAVIGATION_FIXTURE"] = "1"
        return app
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
