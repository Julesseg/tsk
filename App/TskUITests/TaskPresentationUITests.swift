import UIKit
import XCTest

@MainActor final class TaskPresentationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
    }

    func testOccurrenceCircleCompletionAndGenuineFailureKeepSeriesScope() throws {
        for invalid in [true, false] {
            let app = try launch(invalid: invalid)
            selectAllTasks(app)
            let circle = app.buttons["complete-task-row-317F6B43-21B9-477D-86DE-920100159891"]
            XCTAssertTrue(circle.waitForExistence(timeout: 15))
            XCTAssertTrue(circle.label.contains("Complete occurrence"))
            circle.tap()
            if invalid {
                let error = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "No tasks were changed")).firstMatch
                XCTAssertTrue(error.waitForExistence(timeout: 10))
                XCTAssertTrue(circle.exists)
                capture("Occurrence completion failure retains task and visible feedback", app)
            } else {
                XCTAssertTrue(circle.waitForNonExistence(timeout: 15))
                XCTAssertTrue(app.buttons["complete-task-row-3E107402-A498-41E6-BD70-DA1DBDBBF96F"].exists)
                capture("Occurrence completion preserves sibling", app)
                app.terminate(); app.launch()
                selectAllTasks(app)
                XCTAssertFalse(circle.exists)
                XCTAssertTrue(app.buttons["complete-task-row-3E107402-A498-41E6-BD70-DA1DBDBBF96F"].exists)
            }
            app.terminate()
        }
    }

    private func launch(invalid: Bool) throws -> XCUIApplication {
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_UI_ISOLATED_SIMULATOR"] = "1"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TaskwarriorRecurringFixture", withExtension: "json"))
        var loaded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        if invalid {
            let index = try XCTUnwrap(loaded.firstIndex { ($0["attributes"] as? [[String: String]] ?? []).contains { $0["key"] == "mask" } })
            var attributes = try XCTUnwrap(loaded[index]["attributes"] as? [[String: String]])
            let mask = try XCTUnwrap(attributes.firstIndex { $0["key"] == "mask" })
            attributes[mask]["value"] = "WW?"; loaded[index]["attributes"] = attributes
        }
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try JSONSerialization.data(withJSONObject: loaded), as: UTF8.self)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20))
        return app
    }


    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Task presentation " + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
