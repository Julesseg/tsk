import XCTest

@MainActor final class TaskActionURLUITests: XCTestCase {
    func testInstalledCallerReceivesAddedTaskID() throws {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launch()

        let requestID = UUID().uuidString
        var request = URLComponents(string: "tsk-action-fixture://send/" + requestID)!
        request.queryItems = [URLQueryItem(name: "url", value: "tsk://add?description=Fixture&x-success=tsk-action-fixture%3A%2F%2Fdone")]
        XCUIDevice.shared.system.open(try XCTUnwrap(request.url))

        let caller = XCUIApplication(bundleIdentifier: "com.julesseguin.tsk.actionfixture")
        XCTAssertTrue(caller.wait(for: .runningForeground, timeout: 20))
        let receipt = caller.staticTexts["action-fixture-callback-" + requestID]
        XCTAssertTrue(receipt.waitForExistence(timeout: 20))
        let rawURL = try XCTUnwrap(receipt.value as? String)
        let callback = try XCTUnwrap(URLComponents(string: rawURL))
        XCTAssertEqual(callback.host, "done")
        let result = try XCTUnwrap(callback.queryItems?.first { $0.name == "result" }?.value)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
        XCTAssertEqual(payload["success"] as? Bool, true)
        let task = try XCTUnwrap(payload["task"] as? [String: Any])
        let id = try XCTUnwrap(task["uuid"] as? String)
        XCTAssertNotNil(UUID(uuidString: id))
    }
}
