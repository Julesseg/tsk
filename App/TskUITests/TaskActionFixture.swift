import XCTest

@MainActor @discardableResult
func sendTaskURL(_ target: String) throws -> String {
    let requestID = UUID().uuidString
    var request = URLComponents()
    request.scheme = "tsk-action-fixture"
    request.host = "send"
    request.path = "/" + requestID
    request.queryItems = [URLQueryItem(name: "url", value: target)]
    XCUIDevice.shared.system.open(try XCTUnwrap(request.url))

    return requestID
}

@MainActor
var taskActionCaller: XCUIApplication {
    XCUIApplication(bundleIdentifier: "com.julesseguin.tsk.actionfixture")
}

@MainActor
func taskCallback(for target: String, expectedTokens: [String?] = ["a+b", "second"]) throws -> [String: Any] {
    let requestID = try sendTaskURL(target)
    let host = taskActionCaller
    XCTAssertTrue(host.wait(for: .runningForeground, timeout: 20), "Expected iOS to return to the caller")
    let receipt = host.staticTexts["action-fixture-callback-" + requestID]
    XCTAssertTrue(receipt.waitForExistence(timeout: 20), "Expected the caller to receive the callback URL")
    let raw = try XCTUnwrap(receipt.value as? String)
    let url = try XCTUnwrap(URLComponents(string: raw))
    XCTAssertEqual(url.scheme, "tsk-action-fixture")
    XCTAssertEqual(url.queryItems?.filter { $0.name == "token" }.map(\.value), expectedTokens)
    let result = try XCTUnwrap(url.queryItems?.first { $0.name == "result" }?.value)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
}
