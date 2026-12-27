import XCTest

@MainActor
final class TskUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testWorkspaceToolbarsOpenInboxAndExactProjects() throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_UI_DISABLE_ANIMATIONS"] = nil
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        let orphan = UUID().uuidString
        try seedTaskRecords([
            orphan: ["description": "Deadline only", "status": "pending", "due": "2000000000"],
            UUID().uuidString: ["description": "Parent task", "status": "pending", "project": "app.tsk"],
            UUID().uuidString: ["description": "iOS task", "status": "pending", "project": "app.tsk.ios"],
            UUID().uuidString: ["description": "Old task", "status": "completed", "project": "app.history"]
        ], in: app)
        app.launch()
        assertTodayTaskList(app)
        let inbox = app.buttons["open-inbox"]
        let oneTask = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1 item"), object: inbox)
        XCTAssertEqual(XCTWaiter.wait(for: [oneTask], timeout: 10), .completed)
        tapTaskControl(inbox, app: app)
        let deadline = taskRow(named: "Deadline only", app: app)
        XCTAssertTrue(deadline.waitForExistence(timeout: 5))
        tapTaskControl(app.buttons["complete-task-row-" + orphan], app: app)
        XCTAssertTrue(deadline.waitForNonExistence(timeout: 10))
        XCTAssertEqual(inbox.value as? String ?? "", "")

        func projectButton(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", name)).element
        }
        let menu = app.buttons["workspace-menu"]
        tapTaskControl(menu, app: app)
        XCTAssertTrue(projectButton("history").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Planner"].exists)
        tapTaskControl(projectButton("ios"), app: app)
        XCTAssertTrue(taskRow(named: "iOS task", app: app).waitForExistence(timeout: 5))
        tapTaskControl(menu, app: app)
        tapTaskControl(projectButton("tsk"), app: app)
        XCTAssertTrue(taskRow(named: "Parent task", app: app).waitForExistence(timeout: 5))
        XCTAssertFalse(taskRow(named: "iOS task", app: app).exists)

        XCUIDevice.shared.system.open(URL(string: "tsk://open-view?view=inbox")!)
        let back = app.buttons["back-from-task-action"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        tapTaskControl(back, app: app)
        XCTAssertTrue(taskRow(named: "Parent task", app: app).waitForExistence(timeout: 5))
        let options = app.buttons["project-options"]
        tapTaskControl(options, app: app)
        tapTaskControl(app.buttons["Archive"], app: app)
        XCTAssertTrue(app.navigationBars["archive.app.tsk"].waitForExistence(timeout: 5))
        tapTaskControl(inbox, app: app)
        tapTaskControl(menu, app: app)
        let archived = app.buttons["Archived projects"]
        XCTAssertTrue(archived.waitForExistence(timeout: 5))
        XCTAssertTrue(projectButton("history").exists)
        XCTAssertFalse(projectButton("ios").exists)
        tapTaskControl(archived, app: app)
        tapTaskControl(projectButton("tsk"), app: app)
        XCTAssertTrue(taskRow(named: "Parent task", app: app).waitForExistence(timeout: 5))
        tapTaskControl(options, app: app)
        tapTaskControl(app.buttons["Restore"], app: app)
        XCTAssertTrue(app.navigationBars["app.tsk"].waitForExistence(timeout: 5))
        tapTaskControl(menu, app: app)
        XCTAssertTrue(projectButton("ios").waitForExistence(timeout: 5))
        XCTAssertFalse(archived.exists)
        tapTaskControl(projectButton("ios"), app: app)
        XCTAssertTrue(taskRow(named: "iOS task", app: app).waitForExistence(timeout: 5))
        tapTaskControl(menu, app: app)
        tapTaskControl(app.buttons["Browse projects"], app: app)
        let project = app.buttons["project-app.tsk"]
        tapTaskControl(project, app: app)
        XCTAssertTrue(taskRow(named: "Parent task", app: app).waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["workspace-title-text"].wait(for: \.label, toEqual: "app.tsk", timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        openPlanner(app: app)
        assertTodayTaskList(app)
    }

    func testProjectPageRenamesBranchAndDeletesOnlyTheExactProject() throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        try seedTaskRecords([
            UUID().uuidString: ["description": "Parent task", "status": "pending", "project": "app.tsk"],
            UUID().uuidString: ["description": "iOS task", "status": "pending", "project": "app.tsk.ios"],
            UUID().uuidString: ["description": "Sibling task", "status": "pending", "project": "app.tsktools"]
        ], in: app)
        app.launch()
        assertTodayTaskList(app)

        func openProject(_ name: String) {
            tapTaskControl(app.buttons["workspace-menu"], app: app)
            let project = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", name)).element
            tapTaskControl(project, app: app)
        }

        let options = app.buttons["project-options"]
        let parent = taskRow(named: "Parent task", app: app)
        let child = taskRow(named: "iOS task", app: app)
        openProject("ios")
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        XCUIDevice.shared.system.open(URL(string: "tsk://open-view?view=project&project=app.tsk")!)
        let back = app.buttons["back-from-task-action"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        tapTaskControl(options, app: app)
        tapTaskControl(app.buttons["Rename or move…"], app: app)
        let rename = app.alerts["Rename or move project"]
        let path = rename.textFields.firstMatch
        XCTAssertTrue(path.waitForExistence(timeout: 5))
        XCTAssertEqual(path.value as? String, "app.tsk")
        rename.typeText("board.tasks")
        let renamed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "app.tskboard.tasks"), object: path)
        XCTAssertEqual(XCTWaiter.wait(for: [renamed], timeout: 5), .completed, "Project path: \(String(describing: path.value))")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        tapTaskControl(rename.buttons["Save"], app: app)
        XCTAssertTrue(app.navigationBars["app.tskboard.tasks"].waitForExistence(timeout: 5))
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        XCTAssertFalse(child.exists)

        tapTaskControl(back, app: app)
        XCTAssertTrue(app.navigationBars["app.tskboard.tasks.ios"].waitForExistence(timeout: 5))
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        openProject("tasks")
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        tapTaskControl(options, app: app)
        tapTaskControl(app.buttons["Delete project…"], app: app)
        let delete = app.alerts["Delete project?"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        tapTaskControl(delete.buttons["Delete"], app: app)
        XCTAssertTrue(app.navigationBars["No project"].waitForExistence(timeout: 5))
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        XCTAssertFalse(options.exists)

        openProject("ios")
        XCTAssertTrue(app.navigationBars["app.tskboard.tasks.ios"].waitForExistence(timeout: 5))
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        openProject("tsktools")
        XCTAssertTrue(app.navigationBars["app.tsktools"].waitForExistence(timeout: 5))
        XCTAssertTrue(taskRow(named: "Sibling task", app: app).waitForExistence(timeout: 5))
    }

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
        title.typeText("Buy milk\n")
        assertFreshCaptureTitle(title, app: app)
        title.typeText("\n")
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(taskRow(named: "Buy milk", app: app).waitForExistence(timeout: 5))
        let saved = try await storedTasks(app, checkpoint: "saved")
        let added = saved.filter { $0.key != seedID }
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added.first?.value["description"], "Buy milk")
        XCTAssertEqual(added.first?.value["scheduled"], day)
    }

    private func assertFreshCaptureTitle(_ title: XCUIElement, app: XCUIApplication) {
        let blank = NSPredicate(format: "exists == true AND (value == nil OR value == '' OR value == %@)", title.placeholderValue ?? "What needs to be done?")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: blank, object: title)], timeout: 5), .completed)
        XCTAssertTrue(app.keyboards.firstMatch.exists)
    }
}
