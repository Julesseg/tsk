import XCTest

@MainActor final class TaskActionURLUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testActualCallbackDeliveryPreservesArgumentsAndDurableUUIDResultAndReportsInvalidInput() throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launch()
        selectAllTasks(app)
        let success = try taskCallback(for: try actionURL(description: "Callback café & +", extra: []))
        XCTAssertEqual(success["savedLocally"] as? Bool, true)
        let task = try XCTUnwrap(success["task"] as? [String: Any])
        let id = try XCTUnwrap(task["uuid"] as? String)
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(task["description"] as? String, "Callback café & +")
        XCTAssertTrue(task["scheduled"] is NSNull)
        XCTAssertEqual(task["openTaskURL"] as? String, "tsk://open-task?id=" + id)
        capture("Actual caller receives structured success callback", taskActionCaller)
        app.activate()
        XCTAssertTrue(app.buttons["task-" + id].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["workspace-title-text"].label, "All unfinished")
        XCTAssertFalse(app.textFields["task-description"].exists)
        XCTAssertFalse(app.buttons["task-url-back"].exists)
        let failure = try taskCallback(for: try actionURL(description: "Rejected URL task", extra: [URLQueryItem(name: "scheduled", value: "2026-11-05")]))
        XCTAssertEqual(failure["savedLocally"] as? Bool, false)
        XCTAssertEqual(failure["success"] as? Bool, false)
        capture("Actual caller receives validation error callback", taskActionCaller)
        app.terminate()
        app.launch()
        selectAllTasks(app)
        XCTAssertTrue(app.buttons["task-" + id].waitForExistence(timeout: 15))
        XCTAssertFalse(taskRow(named: "Rejected URL task", app: app).exists)
        try sendTaskURL(try XCTUnwrap(task["openTaskURL"] as? String))
        XCTAssertTrue(app.textFields["task-description"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.textFields["task-description"].value as? String, "Callback café & +")
    }

    func testSystemFindURLShowsCombinedResultsAndEmptyStateWithoutChangingWorkspace() throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launch()
        selectAllTasks(app)
        try sendTaskURL("tsk://add?description=Find%20TRAIN&project=Travel&tags=rail&tags=trip&priority=H&scheduled=2026-11-05T08:30:00Z&deadline=2026-11-06T08:30:00Z")
        XCTAssertTrue(taskRow(named: "Find TRAIN", app: app).waitForExistence(timeout: 20))
        try sendTaskURL("tsk://add?description=Find%20child&project=Travel.Rail&tags=rail&tags=trip&priority=H")
        XCTAssertTrue(taskRow(named: "Find child", app: app).waitForExistence(timeout: 15))
        try sendTaskURL("tsk://find?description=train&project=Travel&tags=rail&tags=trip&priority=H&scheduled-from=2026-11-05T08:30:00Z&scheduled-through=2026-11-05T08:30:00Z&deadline-from=2026-11-06T08:30:00Z")
        XCTAssertTrue(app.collectionViews["find-results-list"].waitForExistence(timeout: 15))
        let matches = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "find-task-"))
        XCTAssertEqual(matches.count, 1)
        XCTAssertTrue(matches.firstMatch.label.contains("Find TRAIN"))
        capture("Find URL combined filters show only the exact matching saved task", app)
        matches.firstMatch.tap()
        let title = app.textFields["task-description"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.value as? String, "Find TRAIN")
        tapTaskControl(app.buttons["back-from-linked-task"], app: app)
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 10))
        app.buttons["close-find-results"].tap()
        XCTAssertEqual(app.staticTexts["workspace-title-text"].label, "All unfinished")
        try sendTaskURL("tsk://find?description=No%20such%20task")
        let emptyTitle = app.staticTexts.matching(identifier: "find-results-empty").matching(NSPredicate(format: "label == %@", "No matching tasks")).firstMatch
        XCTAssertTrue(emptyTitle.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["No saved tasks match the supplied filters."].exists)
        capture("Find URL successful empty state", app)
        app.buttons["close-find-results"].tap()
        XCTAssertEqual(app.staticTexts["workspace-title-text"].label, "All unfinished")
        XCTAssertTrue(taskRow(named: "Find child", app: app).exists)
        app.terminate()
        app.launch()
        selectAllTasks(app)
        XCTAssertFalse(app.buttons["close-find-results"].exists)
        XCTAssertTrue(taskRow(named: "Find TRAIN", app: app).waitForExistence(timeout: 15))
        app.buttons["workspace-settings"].tap()
        XCTAssertTrue(app.buttons["close-workspace-settings"].waitForExistence(timeout: 10))
        try sendTaskURL("tsk://find")
        XCTAssertTrue(app.alerts["Task action"].waitForExistence(timeout: 15))
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["close-workspace-settings"].exists)
        app.buttons["close-workspace-settings"].tap()
    }

    func testModifyURLSettlesActiveEditingRevealsTimedResultAndPreservesInvalidDraft() throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_INTENT_DESCRIPTION"] = "Before Modify"
        app.launch()
        selectAllTasks(app)
        let row = taskRow(named: "Before Modify", app: app)
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        let id = try XCTUnwrap(UUID(uuidString: String(row.identifier.dropFirst(5)))).uuidString
        row.tap()
        let title = app.textFields["task-description"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        replaceTaskText(title, with: "Draft saved before Modify", app: app)
        try sendTaskURL("tsk://modify?id=\(id)&scheduled=2026-11-05T08:30:30Z&deadline=2026-11-06T09:45:00Z")
        XCTAssertTrue(app.buttons["row-scheduled"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["row-deadline"].exists)
        XCTAssertEqual(title.value as? String, "Draft saved before Modify")
        capture("Modify reveals the saved task with independent timed dates after settling an active edit", app)
        replaceTaskText(title, with: "   ", app: app)
        try sendTaskURL("tsk://modify?id=\(id)&description=Must%20not%20save")
        XCTAssertTrue(app.alerts["Task action"].waitForExistence(timeout: 15))
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "   ")
        XCTAssertTrue(app.staticTexts["draft-error"].exists)
        capture("Invalid active draft remains editable after rejected Modify navigation", app)
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "TSK_TEST_INTENT_DESCRIPTION")
        app.launch()
        selectAllTasks(app)
        XCTAssertTrue(taskRow(named: "Draft saved before Modify", app: app).waitForExistence(timeout: 15))
        XCTAssertFalse(taskRow(named: "Must not save", app: app).exists)
    }

    func testSystemDeleteCallbackReturnsDurableDeletedResultAndRejectsSubsequentOpen() async throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        let id = UUID().uuidString
        let attributes = ["status": "pending", "description": "Delete callback", "project": "Travel", "tag_trip": ""]
        let record: [String: Any] = ["id": id, "attributes": attributes.map { ["key": $0.key, "value": $0.value] }]
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try JSONSerialization.data(withJSONObject: [record]), as: UTF8.self)
        app.launch()
        try sendTaskURL("tsk://find?description=Delete%20callback&status=all")
        XCTAssertTrue(app.buttons["find-task-" + id].waitForExistence(timeout: 15))
        let url = "tsk://delete?id=" + id + "&x-success=tsk-action-fixture%3A%2F%2Fdone%3Ftoken%3Da%252Bb%26token%3Dsecond"
        for _ in 0..<2 {
            let result = try taskCallback(for: url)
            XCTAssertEqual(result["success"] as? Bool, true)
            XCTAssertEqual(result["savedLocally"] as? Bool, true)
            let deleted = try XCTUnwrap(result["task"] as? [String: Any])
            XCTAssertEqual(deleted["uuid"] as? String, id)
            XCTAssertEqual(deleted["status"] as? String, "deleted")
            XCTAssertEqual(deleted["project"] as? String, "Travel")
            XCTAssertEqual(deleted["tags"] as? [String], ["trip"])
        }
        try sendTaskURL("tsk://open-task?id=" + id)
        XCTAssertTrue(app.alerts["Task action"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.alerts.staticTexts["This task is no longer available."].exists)
        app.alerts.buttons["OK"].tap()
        XCTAssertFalse(app.textFields["task-description"].exists)
        XCTAssertTrue(app.staticTexts["No matching tasks"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["find-task-" + id].exists)
        app.buttons["close-find-results"].tap()
        let found = try taskCallback(for: "tsk://find?status=all&description=Delete%20callback&x-success=tsk-action-fixture%3A%2F%2Fdone%3Ftoken%3Da%252Bb%26token%3Dsecond")
        XCTAssertEqual((found["tasks"] as? [[String: Any]])?.count, 0)
        let saved = try await storedTasks(app, checkpoint: "deleted")
        XCTAssertEqual(saved[id]?["status"], "deleted")
    }

    func testCompleteURLRevealsSavedTaskAndReportsUndeliverableCallback() async throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launch()
        selectAllTasks(app)
        let added = try XCTUnwrap(try taskCallback(for: try actionURL(description: "Complete URL train", extra: [
            URLQueryItem(name: "project", value: "Travel"), URLQueryItem(name: "tags", value: "trip"),
            URLQueryItem(name: "priority", value: "H"), URLQueryItem(name: "scheduled", value: "2026-11-05T08:30:00Z"),
            URLQueryItem(name: "deadline", value: "2026-11-06T08:00:00Z")
        ]))["task"] as? [String: Any])
        let id = try XCTUnwrap(added["uuid"] as? String)
        let result = try taskCallback(for: try completionURL(id: id))
        XCTAssertEqual(result["savedLocally"] as? Bool, true)
        let completed = try XCTUnwrap(result["task"] as? [String: Any])
        XCTAssertEqual(completed["status"] as? String, "completed")
        for key in ["uuid", "description", "project", "tags", "priority", "scheduled", "deadline", "openTaskURL"] {
            XCTAssertEqual(completed[key] as? NSObject, added[key] as? NSObject, key)
        }
        capture("Installed caller receives rich saved completion", taskActionCaller)
        try sendTaskURL("tsk://complete?id=" + id)
        let title = app.textFields["task-description"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertEqual(title.value as? String, "Complete URL train")
        XCTAssertTrue(app.buttons["back-from-linked-task"].exists)
        capture("Completed task expands in its containing list", app)
        replaceTaskText(title, with: "Saved before repeated completion", app: app)
        try sendTaskURL(try completionURL(id: id, callback: "tsk-unregistered-fixture://done"))
        XCTAssertTrue(app.alerts["Task action"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "saved locally")).firstMatch.exists)
        app.alerts.buttons["OK"].tap()
        let saved = try await storedTasks(app, checkpoint: "repeated-completion")
        let task = try XCTUnwrap(saved[id])
        XCTAssertEqual(task["status"], "completed")
        XCTAssertEqual(task["description"], "Saved before repeated completion")
    }

    private func completionURL(id: String, callback: String = "tsk-action-fixture://done?token=a%2Bb&token=second") throws -> String {
        var url = URLComponents(string: "tsk://complete")!
        url.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "x-success", value: callback), URLQueryItem(name: "x-error", value: callback)]
        return try XCTUnwrap(url.url?.absoluteString)
    }

    private func actionURL(description: String, extra: [URLQueryItem]) throws -> String {
        var components = URLComponents(string: "tsk://add")!
        components.queryItems = [URLQueryItem(name: "description", value: description), URLQueryItem(name: "x-success", value: "tsk-action-fixture://done?token=a%2Bb&token=second"), URLQueryItem(name: "x-error", value: "tsk-action-fixture://error?token=a%2Bb&token=second")] + extra
        return try XCTUnwrap(components.url?.absoluteString)
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
