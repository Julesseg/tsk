import XCTest

@MainActor
final class SeriesMetadataUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testSeriesMetadataPreviewCancelSaveAndPersistentFutureOccurrences() async throws {
        let path = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "TaskwarriorRecurringFixture", withExtension: "json"))
        var records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [[String: Any]])
        let parentIndex = try XCTUnwrap(records.firstIndex { ($0["attributes"] as? [[String: String]] ?? []).contains { $0["key"] == "mask" } })
        let parentID = try XCTUnwrap(records[parentIndex]["id"] as? String)
        for index in records.indices {
            var attributes = try XCTUnwrap(records[index]["attributes"] as? [[String: String]])
            if index == parentIndex {
                let mask = try XCTUnwrap(attributes.firstIndex { $0["key"] == "mask" })
                attributes[mask]["value"] = "+WW"
            } else if attributes.contains(where: { $0["key"] == "imask" && $0["value"] == "0" }) {
                let status = try XCTUnwrap(attributes.firstIndex { $0["key"] == "status" })
                attributes[status]["value"] = "completed"
                attributes.append(["key": "end", "value": "1792144700"])
            }
            records[index]["attributes"] = attributes
        }
        let futureIDs = records.compactMap { record -> String? in
            let attributes = record["attributes"] as? [[String: String]] ?? []
            return attributes.contains { $0["key"] == "parent" } && attributes.contains { $0["key"] == "status" && $0["value"] == "pending" } ? record["id"] as? String : nil
        }
        let app = taskTestApplication()
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self)
        app.launch()
        openTemplate(parentID, app: app)
        XCTAssertTrue(app.buttons["edit-series-metadata"].waitForExistence(timeout: 10))
        app.buttons["edit-series-metadata"].tap()
        let emptyDescription = app.textFields["series-description"].exists ? app.textFields["series-description"] : app.textViews["series-description"]
        XCTAssertTrue(emptyDescription.waitForExistence(timeout: 10))
        replaceTaskText(emptyDescription, with: "", app: app, selection: .commandA)
        hideKeyboard(app)
        app.buttons["preview-series-metadata"].tap()
        XCTAssertTrue(app.staticTexts["series-metadata-error"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["series-metadata-error"].label.contains("description"))
        capture("Invalid series metadata remains editable without saving", app)
        changeDescription(app)
        app.buttons["preview-series-metadata"].tap()
        assertPreview(futureIDs, app: app)
        capture("Series preview lists two unfinished occurrences and excludes completed history", app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["edit-series-metadata"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["series-template-description"].label, "Generated weekly")
        app.buttons["edit-series-metadata"].tap()
        changeDescription(app)
        let project = app.textFields["task-project"]
        XCTAssertTrue(revealTaskElement(project, in: "series-metadata-form", app: app, bottomInset: app.otherElements["series-keyboard-dismissal"].firstMatch))
        project.tap()
        project.typeText("Series.Work")
        hideKeyboard(app)
        let note = app.descendants(matching: .any)["series-new-annotation"].firstMatch
        guard revealTaskElement(note, in: "series-metadata-form", app: app) else { return }
        guard note.elementType == .textField || note.elementType == .textView else {
            XCTFail("The revealed series annotation must be a native text input: " + note.debugDescription)
            return
        }
        tapTaskControl(note, app: app)
        note.typeText("Series metadata note")
        hideKeyboard(app)
        app.buttons["preview-series-metadata"].tap()
        assertPreview(futureIDs, app: app)
        app.buttons["save-series-metadata"].tap()
        XCTAssertTrue(app.collectionViews["series-metadata-form"].waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.buttons["edit-series-metadata"].exists)
        XCTAssertEqual(app.staticTexts["series-template-description"].label, "Revised series metadata")
        capture("Series metadata saved through the shared atomic path", app)
        XCTAssertTrue(revealTaskElement(app.buttons["view-series-occurrences"], in: "series-template-form", app: app))
        app.buttons["view-series-occurrences"].tap()
        for id in futureIDs {
            XCTAssertTrue(app.buttons["series-history-" + id].waitForExistence(timeout: 10))
        }
        XCTAssertTrue(app.staticTexts["Completed history"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["raw-attribute-mask"].firstMatch.exists)
        capture("Series history retains unfinished occurrences and completed history", app)
        app.terminate()
        let saved = try await storedTasks(app, checkpoint: "saved")
        XCTAssertEqual(saved.count, records.count)
        for id in [parentID] + futureIDs {
            let attributes = try XCTUnwrap(saved[try XCTUnwrap(UUID(uuidString: id)).uuidString])
            XCTAssertEqual(attributes["description"], "Revised series metadata")
            XCTAssertEqual(attributes["project"], "Series.Work")
            XCTAssertTrue(attributes.contains { $0.key.hasPrefix("annotation_") && $0.value == "Series metadata note" })
        }
        for record in records {
            let entries = try XCTUnwrap(record["attributes"] as? [[String: String]])
            if entries.contains(where: { $0["key"] == "status" && $0["value"] == "completed" }) {
                let id = try XCTUnwrap(UUID(uuidString: try XCTUnwrap(record["id"] as? String)))
                let attributes = try XCTUnwrap(saved[id.uuidString])
                for entry in entries { XCTAssertEqual(attributes[try XCTUnwrap(entry["key"])], entry["value"], "Completed history must stay unchanged") }
            }
        }
    }

    private func openTemplate(_ id: String, app: XCUIApplication) {
        openWorkspaceSetting("recurring-templates", app: app)
        let row = app.buttons["recurring-template-" + id]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
    }

    private func changeDescription(_ app: XCUIApplication) {
        let field = app.textFields["series-description"].exists ? app.textFields["series-description"] : app.textViews["series-description"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        replaceTaskText(field, with: "Revised series metadata", app: app, selection: .commandA)
        hideKeyboard(app)
    }

    private func assertPreview(_ ids: [String], app: XCUIApplication) {
        XCTAssertTrue(app.buttons["save-series-metadata"].waitForExistence(timeout: 10))
        let count = app.staticTexts["series-preview-count"]
        XCTAssertTrue(revealTaskElement(count, in: "series-metadata-form", app: app))
        XCTAssertEqual(count.label, "2 future unfinished occurrences")
        for id in ids { XCTAssertTrue(revealTaskElement(app.descendants(matching: .any)["series-preview-" + id].firstMatch, in: "series-metadata-form", app: app)) }
    }

    private func hideKeyboard(_ app: XCUIApplication) {
        if app.buttons["dismiss-series-keyboard"].exists { tapTaskControl(app.buttons["dismiss-series-keyboard"], app: app) }
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
