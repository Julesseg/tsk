import XCTest

@MainActor
final class SynchronizationUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testConnectionValidationAndServerFailureRetainOfflineTask() throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        let id = UUID().uuidString
        let now = "1792144800"
        app.launchEnvironment["TSK_TEST_NOW"] = now
        try seedTaskRecords([id: ["status": "pending", "description": "Offline work survives server failure", "scheduled": now]], in: app)
        app.launch()
        let offlineTask = app.buttons["task-" + id]
        XCTAssertTrue(offlineTask.waitForExistence(timeout: 10))
        XCTAssertTrue(revealSynchronizationSettings(app))
        app.buttons["synchronization-settings"].tap()
        let server = app.textFields["sync-server-url"]
        XCTAssertTrue(server.waitForExistence(timeout: 5))
        capture("Synchronization unconfigured", app)
        server.tap()
        server.typeText("http://127.0.0.1:1")
        let secret = app.secureTextFields["sync-encryption-secret"]
        secret.tap()
        secret.typeText("isolated-ui-test-secret")
        if app.buttons["dismiss-sync-keyboard"].exists { tapTaskControlAtCenter(app.buttons["dismiss-sync-keyboard"], app: app) }
        app.buttons["save-sync-connection"].tap()
        XCTAssertTrue(app.staticTexts["sync-error"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["sync-error"].label.contains("client ID"))
        capture("Connection validation", app)
        let client = app.textFields["sync-client-id"]
        client.tap()
        client.typeText("6F88CFF9-4727-4699-8B5E-EE6D530498E4")
        if app.buttons["dismiss-sync-keyboard"].exists { tapTaskControlAtCenter(app.buttons["dismiss-sync-keyboard"], app: app) }
        app.buttons["save-sync-connection"].tap()
        XCTAssertTrue(app.staticTexts["sync-connection-saved"].waitForExistence(timeout: 5))
        capture("Connection saved before server verification", app)
        app.buttons["sync-now"].tap()
        XCTAssertTrue(app.staticTexts["sync-error"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["sync-error"].label.contains("locally saved tasks remain"))
        capture("Real server connection failure", app)
        app.buttons["Disconnect"].tap()
        XCTAssertEqual(app.staticTexts["sync-status"].label, "Local tasks only")
        closeSynchronizationSettings(app)
        XCTAssertTrue(offlineTask.waitForExistence(timeout: 5))
    }

    private func revealSynchronizationSettings(_ app: XCUIApplication) -> Bool {
        revealWorkspaceSetting("synchronization-settings", app: app)
    }

    private func closeSynchronizationSettings(_ app: XCUIApplication) {
        tapBack(from: "Synchronization", to: "Settings", app: app)
        tapTaskControl(app.buttons["close-workspace-settings"], app: app)
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
