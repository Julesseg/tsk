import XCTest

@MainActor @discardableResult
func sendTaskURL(_ target: String) throws -> XCUIApplication {
    let requestID = UUID().uuidString
    var request = URLComponents()
    request.scheme = "tsk-action-fixture"
    request.host = "prepare"
    request.path = "/" + requestID
    request.queryItems = [URLQueryItem(name: "url", value: target)]
    XCUIDevice.shared.system.open(try XCTUnwrap(request.url))

    let host = XCUIApplication(bundleIdentifier: "com.julesseguin.tsk.actionfixture")
    let open = host.buttons["action-fixture-open-" + requestID]
    XCTAssertTrue(open.waitForExistence(timeout: 10), "The caller must receive this request before sending it")
    open.tap()
    return host
}

@MainActor
func taskCallback(_ host: XCUIApplication, expectedTokens: [String?] = ["a+b", "second"]) throws -> [String: Any] {
    XCTAssertTrue(host.wait(for: .runningForeground, timeout: 20), "Expected iOS to return to the caller")
    let receipt = host.staticTexts["action-fixture-callback"]
    XCTAssertTrue(receipt.waitForExistence(timeout: 20), "Expected the caller to receive the callback URL")
    let raw = try XCTUnwrap(receipt.value as? String)
    let url = try XCTUnwrap(URLComponents(string: raw))
    XCTAssertEqual(url.scheme, "tsk-action-fixture")
    XCTAssertEqual(url.queryItems?.filter { $0.name == "token" }.map(\.value), expectedTokens)
    let result = try XCTUnwrap(url.queryItems?.first { $0.name == "result" }?.value)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
}
