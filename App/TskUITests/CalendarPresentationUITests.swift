import UIKit
import XCTest

@MainActor final class CalendarPresentationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
    }

    func testHidingCalendarRemovesItsEventAndKeepsTaskUsable() throws {
        let app = taskTestApplication()
        let id = UUID().uuidString
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = id
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_UI_ISOLATED_SIMULATOR"] = "1"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "populated"
        try seedTaskRecords([id: ["description": "Prepare the release", "status": "pending", "scheduled": "1792144800"]], in: app)
        app.launch()

        let personalEvent = event("Untitled event", app)
        let task = taskRow(named: "Prepare the release", app: app)
        XCTAssertTrue(personalEvent.waitForExistence(timeout: 10))
        XCTAssertTrue(task.isHittable)
        openCalendarSettings(app)
        setCalendarVisibility("calendar-visibility-personal", visible: false, app: app)
        closeCalendarSettings(app)
        XCTAssertTrue(event("Team offsite", app).waitForExistence(timeout: 10))
        XCTAssertTrue(personalEvent.waitForNonExistence(timeout: 5))
        XCTAssertTrue(task.isHittable)
    }

    private func openCalendarSettings(_ app: XCUIApplication) {
        tapTaskControl(app.buttons["workspace-settings"], app: app)
        let calendar = app.buttons["calendar-display-settings"]
        XCTAssertTrue(revealTaskElement(calendar, in: "workspace-settings-list", app: app, requireFullVisibility: true))
        tapTaskControl(calendar, app: app)
        XCTAssertTrue(app.collectionViews["calendar-display-settings-form"].waitForExistence(timeout: 10))
    }

    private func closeCalendarSettings(_ app: XCUIApplication) {
        tapTaskControl(app.navigationBars["Calendar"].buttons.firstMatch, app: app)
        tapTaskControl(app.buttons["close-workspace-settings"], app: app)
    }

    private func event(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "calendar-event-", title)).firstMatch
    }
}

@MainActor extension XCTestCase {
    func setCalendarVisibility(_ identifier: String, visible: Bool, app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.switches[identifier].firstMatch
        guard revealTaskElement(row, in: "calendar-display-settings-form", app: app, requireFullVisibility: true, file: file, line: line) else { return }
        let control = row.switches.firstMatch.exists ? row.switches.firstMatch : row
        guard control.isEnabled, control.isHittable else {
            XCTFail("Calendar switch is not ready: \(identifier)", file: file, line: line)
            return
        }
        recordTaskSwitchInteraction(row: row, selected: control, phase: "before", app: app)
        // The native switch's press recognizer can reject XCUITest's shortest taps.
        control.press(forDuration: 0.15)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", visible ? "1" : "0"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, file: file, line: line)
        recordTaskSwitchInteraction(row: row, selected: control, phase: "after", app: app)
    }
}
