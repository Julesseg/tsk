import UIKit
import XCTest

@MainActor final class TaskRowEditingUITests: XCTestCase {
    private let taskID = "A0000000-0000-0000-0000-000000000001"
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }
    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
    }

    func testOutsideSaveRetainsInvalidDraftAndCompletesEditedTask() async throws {
        let app = try launch(attributes: ["description": "", "annotation_1792144800": "Original note"])
        let title = expandTask(app)
        let existing = app.descendants(matching: .any)["row-note-annotation_1792144800"].firstMatch
        XCTAssertTrue(revealTaskElement(existing, in: app.scrollViews["task-row-editor"], app: app))
        focusTaskText(existing, app: app)
        existing.typeText("!")
        closeTaskRow(app)
        XCTAssertTrue(app.staticTexts["draft-error"].waitForExistence(timeout: 5))
        XCTAssertTrue(title.exists)
        focusTaskText(title, app: app)
        title.typeText("Release revised")
        dismissTaskRowKeyboard(app)
        let note = app.descendants(matching: .any)["row-note-input"].firstMatch
        focusTaskText(note, app: app)
        note.typeText("Added note")
        dismissTaskRowKeyboard(app)
        closeTaskRow(app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        XCTAssertTrue(taskRow(named: "Release revised", app: app).waitForExistence(timeout: 5))
        let complete = app.buttons["complete-task-row-" + taskID]
        tapTaskControl(complete, app: app)
        XCTAssertTrue(complete.waitForNonExistence(timeout: 10))
        let saved = try await storedTasks(app, checkpoint: "completed")
        let task = try XCTUnwrap(saved[taskID])
        XCTAssertEqual(task["description"], "Release revised")
        let editedNote = try XCTUnwrap(task["annotation_1792144800"]).components(separatedBy: "!")
        XCTAssertEqual(editedNote.count, 2)
        XCTAssertEqual(editedNote.joined(), "Original note")
        XCTAssertEqual(task["annotation_1792144801"], "Added note")
        XCTAssertEqual(task["status"], "completed")
        XCTAssertNotNil(task["end"])
    }

    func testRemovingScheduledKeepsEditorOpenUntilTaskLeavesToday() throws {
        let app = try launch(onToday: true)
        let plannerSheet = app.scrollViews["planner-sheet-content"]
        XCTAssertTrue(plannerSheet.waitForExistence(timeout: 5))
        let compactFrame = plannerSheet.frame
        let title = expandTask(app)
        XCTAssertTrue(title.exists)
        XCTAssertTrue(plannerSheet.exists, "Expanding a task must keep the native planner sheet on screen")
        XCTAssertEqual(plannerSheet.frame, compactFrame)
        XCTAssertEqual(app.collectionViews["task-list"].frame.maxY, app.frame.maxY, accuracy: 1,
                       "Expanded task rows must keep drawing beneath the floating planner sheet")
        closeTaskRow(app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(plannerSheet.exists, "Collapsing a task must leave the native planner sheet on screen")
        XCTAssertEqual(plannerSheet.frame, compactFrame)

        _ = expandTask(app)
        openTaskRowParameter("deadline", app: app)
        XCTAssertTrue(app.buttons["close-row-parameter"].waitForExistence(timeout: 5))
        XCTAssertEqual(plannerSheet.frame, compactFrame)
        try tapOutsideParameter(app)
        XCTAssertTrue(plannerSheet.waitForExistence(timeout: 5))
        XCTAssertEqual(plannerSheet.frame, compactFrame)

        openTaskRowParameter("scheduled", app: app)
        let removeScheduled = app.buttons["remove-scheduled"]
        XCTAssertTrue(removeScheduled.waitForExistence(timeout: 5))
        XCTAssertEqual(plannerSheet.frame, compactFrame)
        let toggle = app.switches["scheduled-has-time"].firstMatch
        let switchFrame = toggle.frame
        setDatePickerTime(false, toggle: toggle)
        XCTAssertEqual(toggle.frame, switchFrame)
        setDatePickerTime(true, toggle: toggle)
        XCTAssertEqual(toggle.frame, switchFrame)
        app.datePickers["scheduled-time-picker"].buttons.firstMatch.tap()
        let minutes = app.pickerWheels.element(boundBy: 1)
        XCTAssertTrue(minutes.waitForExistence(timeout: 5))
        minutes.adjust(toPickerWheelValue: "01")
        app.buttons["PopoverDismissRegion"].tap()
        XCTAssertTrue(minutes.waitForNonExistence(timeout: 5))
        removeScheduled.tap()
        XCTAssertTrue(title.isHittable)
        closeTaskRow(app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-" + taskID].waitForNonExistence(timeout: 10))
        XCTAssertTrue(plannerSheet.waitForExistence(timeout: 5))
        assertTodayTaskList(app)
    }

    func testNativeProjectMenuRetainsScrolledPositionWhileOpen() throws {
        let projects = (1...80).map { String(format: "Sample project %03d", $0) }
        let options = ["No project", "Release"] + projects + ["New project…"]
        let target = projects[29]
        let app = try launch(isolated: true, projects: projects)
        _ = expandTask(app)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        openTaskRowParameter("project", app: app)
        let initial = try settledProjectMenu(app, options: options)
        XCTAssertNil(initial.rows[target], "The target must start outside the visible menu neighborhood")
        var before = initial
        for _ in 0..<12 where before.rows[target] == nil {
            let viewport = before.viewport
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let x = viewport.midX - before.applicationFrame.minX
            let y = viewport.minY - before.applicationFrame.minY
            let start = origin.withOffset(CGVector(dx: x, dy: y + viewport.height * 0.8))
            let end = origin.withOffset(CGVector(dx: x, dy: y + viewport.height * 0.2))
            let first = try XCTUnwrap(before.rows.keys.compactMap { options.firstIndex(of: $0) }.min())
            if first < options.firstIndex(of: target)! {
                start.press(forDuration: 0.05, thenDragTo: end)
            } else {
                end.press(forDuration: 0.05, thenDragTo: start)
            }
            before = try settledProjectMenu(app, options: options)
        }
        XCTAssertNotNil(before.rows[target])
        let pairs = projects.indices.dropLast().map { [projects[$0], projects[$0 + 1]] }.filter { pair in
            pair.allSatisfy { label in
                before.rows[label].map { before.viewport.insetBy(dx: 0, dy: 8).contains($0.frame) } == true
                    && initial.rows[label] == nil
            }
        }
        let anchors = try XCTUnwrap(pairs.min { left, right in
            abs(before.rows[left[0]]!.frame.midY - before.viewport.midY)
                < abs(before.rows[right[0]]!.frame.midY - before.viewport.midY)
        }, "Two consecutive scrolled projects must settle away from the viewport edges and initial neighborhood")
        let selectionTarget = anchors[0]
        XCTAssertLessThan(before.rows[anchors[0]]!.frame.midY, before.rows[anchors[1]]!.frame.midY)
        XCTAssertEqual(app.buttons["row-project"].value as? String, "Release")
        let started = ProcessInfo.processInfo.systemUptime
        XCTContext.runActivity(named: "Project menu untouched retention interval: 10 seconds") { _ in
            let elapsed = XCTestExpectation(description: "No input or accessibility reads during retention")
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { elapsed.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [elapsed], timeout: 11), .completed)
        }
        let exposure = ProcessInfo.processInfo.systemUptime - started
        let after = try projectMenuPosition(app, options: options)
        let evidence = XCTAttachment(string: "exposureSeconds=\(exposure)\nanchors=\(anchors)\ninitial=\(initial)\nbefore=\(before)\nafter=\(String(describing: after))")
        evidence.name = "Retained native Project menu geometry"
        evidence.lifetime = .keepAlways
        add(evidence)
        let endpoint = try XCTUnwrap(after, "The same logical Project menu must remain open")
        XCTAssertGreaterThanOrEqual(exposure, 10)
        for label in anchors {
            let geometry = try XCTUnwrap(before.rows[label])
            let current = try XCTUnwrap(endpoint.rows[label], "Endpoint anchor unavailable: \(label); inspect fresh neighborhood/video to distinguish reset from AX coverage")
            XCTAssertEqual(current.frame.minY, geometry.frame.minY, accuracy: 2, "Project moved without input: \(label)")
        }
        let selected = try XCTUnwrap(endpoint.rows[selectionTarget]).frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: selected.midX - endpoint.applicationFrame.minX, dy: selected.midY - endpoint.applicationFrame.minY
        )).tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", selectionTarget)).firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["row-project"].value as? String, selectionTarget)
    }

    func testNativeProjectMenuDismissesTitleAndNoteKeyboard() throws {
        let app = try launch(isolated: true)
        let title = expandTask(app)
        let originalTitle = try XCTUnwrap(title.value as? String)
        focusTaskText(title, app: app)
        openTaskRowParameter("project", app: app)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        tapTaskPickerOption("Release", options: ["No project", "Release", "New project…"], app: app)
        let note = app.descendants(matching: .any)["row-note-input"].firstMatch
        XCTAssertTrue(revealTaskElement(note, in: app.scrollViews["task-row-editor"], app: app))
        focusTaskText(note, app: app)
        note.typeText("Focused note survives menu")
        verifyProjectMenuPresentation(app)
        XCTAssertEqual(note.value as? String, "Focused note survives menu")
        focusTaskText(title, app: app)
        title.typeText(" title retained")
        let editedTitle = try XCTUnwrap(title.value as? String)
        XCTAssertEqual(editedTitle.components(separatedBy: " title retained").count, 2)
        XCTAssertEqual(editedTitle.replacingOccurrences(of: " title retained", with: ""), originalTitle)
        dismissTaskRowKeyboard(app)
        focusTaskText(note, app: app)
        note.typeText(" and editable")
        let editedNote = try XCTUnwrap(note.value as? String)
        XCTAssertEqual(editedNote.components(separatedBy: " and editable").count, 2)
        XCTAssertEqual(editedNote.replacingOccurrences(of: " and editable", with: ""), "Focused note survives menu")
        dismissTaskRowKeyboard(app)
    }

    private func verifyProjectMenuPresentation(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        openTaskRowParameter("project", app: app)
        let keyboardDeadline = ProcessInfo.processInfo.systemUptime + 5
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), file: file, line: line)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime, keyboardDeadline, file: file, line: line)
        tapTaskPickerOption("New project…", options: ["No project", "Release", "New project…"], app: app, file: file, line: line)
        let field = app.textFields["row-project-input"]
        let appearanceDeadline = ProcessInfo.processInfo.systemUptime + 5
        XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(field.value as? String, "Release", file: file, line: line)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime, appearanceDeadline, file: file, line: line)
        app.buttons["close-row-parameter"].tap()
        let dismissalDeadline = ProcessInfo.processInfo.systemUptime + 5
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(app.buttons["row-project"].value as? String, "Release", file: file, line: line)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime, dismissalDeadline, file: file, line: line)
    }

    func testInvalidTagRetainsDraftUntilCorrected() async throws {
        let app = try launch()
        let title = expandTask(app)
        openTaskRowParameter("tags", app: app)
        let input = app.textFields["row-tag-input"]
        replaceTaskText(input, with: "bad tag")
        try tapOutsideParameter(app)
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        closeTaskRow(app)
        XCTAssertTrue(app.staticTexts["draft-error"].waitForExistence(timeout: 5))
        XCTAssertTrue(title.exists)
        openTaskRowParameter("tags", app: app)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "bad tag")
        replaceTaskText(input, with: "next")
        app.buttons["close-row-parameter"].tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        closeTaskRow(app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        let saved = try await storedTasks(app, checkpoint: "tagged")
        XCTAssertEqual(saved[taskID]?["tag_next"], "")
    }

    func testLongTitleNearBottomKeepsKeyboardAndScrollingUsable() throws {
        let app = try launch(largeText: true)
        let row = app.buttons["task-" + taskID]
        XCTAssertTrue(revealTaskElement(row, in: "task-list", app: app))
        row.tap()
        let title = app.textFields["task-description"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let notes = app.descendants(matching: .any)["row-note-input"].firstMatch
        XCTAssertTrue(revealTaskElement(notes, in: app.scrollViews["task-row-editor"], app: app))
        XCTAssertLessThanOrEqual(notes.frame.maxY, taskContentBottom(app))
        title.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertLessThan(title.frame.maxY, app.keyboards.firstMatch.frame.minY)
        let marker = "729"
        title.typeText(marker)
        let editAppeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", marker), object: title)
        XCTAssertEqual(XCTWaiter.wait(for: [editAppeared], timeout: 5), .completed, "The title must show the typed edit")
        let editedTitle = try XCTUnwrap(title.value as? String)
        dismissTaskRowKeyboard(app)
        let list = app.collectionViews["task-list"]
        let originalY = title.frame.minY
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(!title.exists || title.frame.minY > originalY + 30, "The list must scroll from outside the expanded row without pinning it")
        XCTAssertFalse(app.buttons["task-" + taskID].exists, "Scrolling must not close the draft")
        for _ in 0..<4 where !title.isHittable { list.swipeUp() }
        XCTAssertTrue(title.isHittable)
        XCTAssertEqual(title.value as? String, editedTitle)
        closeTaskRow(app)
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
    }

    private func expandTask(_ app: XCUIApplication) -> XCUIElement {
        expandTaskRow(app.buttons["task-" + taskID], app: app)
        return app.textFields["task-description"]
    }

    private struct ProjectMenuPosition: Equatable {
        let applicationFrame: CGRect
        let viewport: CGRect
        let rows: [String: TaskNativeMenuOptionGeometry]
    }

    private func projectMenuPosition(_ app: XCUIApplication, options: [String], diagnostic: ((String) -> Void)? = nil) throws -> ProjectMenuPosition? {
        let application = try app.snapshot()
        let windows = application.children.filter { $0.elementType == .window }.map(\.frame)
        let order = Dictionary(uniqueKeysWithValues: options.enumerated().map { ($0.element, $0.offset) })
        var pending: [(any XCUIElementSnapshot, [CGRect])] = [(application, [])]
        var matches: [ProjectMenuPosition] = []
        var samples: [String] = []
        while let (snapshot, ancestors) = pending.popLast() {
            let frames = ancestors + [snapshot.frame]
            if snapshot.elementType == .collectionView {
                let choices = snapshot.children.filter { $0.elementType == .cell }.flatMap { cell in
                    cell.children.filter { $0.elementType == .button }.map { (cell.frame, $0) }
                }
                let labels = choices.map { $0.1.label }
                samples.append("collection=\(snapshot.frame) ancestors=\(ancestors) labels=\(labels)")
                if labels.count >= 3, Set(labels).count == labels.count,
                   labels.allSatisfy({ order[$0] != nil }),
                   labels == labels.sorted(by: { order[$0]! < order[$1]! }) {
                    var rows: [String: TaskNativeMenuOptionGeometry] = [:]
                    for (cellFrame, button) in choices where button.isEnabled {
                        if let row = TaskNativeMenuOptionGeometry(frame: button.frame, ancestorFrames: frames + [cellFrame])
                            .visibleInApplication(application.frame, windowFrames: windows) {
                            rows[button.label] = row
                        }
                    }
                    samples.append("visibleRows=\(rows)")
                    if rows.count >= 3, let row = rows.values.first {
                        let viewport = row.ancestorFrames.dropLast().reduce(row.ancestorFrames[0]) { $0.intersection($1) }
                        matches.append(ProjectMenuPosition(applicationFrame: row.ancestorFrames[0], viewport: viewport,
                                                           rows: rows))
                    }
                }
            }
            pending.append(contentsOf: snapshot.children.map { ($0, frames) })
        }
        diagnostic?(samples.joined(separator: "\n"))
        return matches.count == 1 ? matches[0] : nil
    }

    private func settledProjectMenu(_ app: XCUIApplication, options: [String]) throws -> ProjectMenuPosition {
        let deadline = ProcessInfo.processInfo.systemUptime + TaskControlReadinessPolicy.accessibilityAdmissionTimeout
        var previous: ProjectMenuPosition?
        var stableSince = ProcessInfo.processInfo.systemUptime
        var accepted: ProjectMenuPosition?
        var lastSample = "not sampled"
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard ProcessInfo.processInfo.systemUptime < deadline,
                  let current = try? self.projectMenuPosition(app, options: options, diagnostic: { lastSample = $0 }),
                  ProcessInfo.processInfo.systemUptime < deadline else { previous = nil; return false }
            let now = ProcessInfo.processInfo.systemUptime
            if previous == current, now - stableSince >= 0.3 { accepted = current; return true }
            if previous != current { stableSince = now }
            previous = current
            return false
        }, object: nil)
        let outcome = XCTWaiter.wait(for: [ready], timeout: max(0, deadline - ProcessInfo.processInfo.systemUptime))
        if outcome != .completed {
            let evidence = XCTAttachment(string: lastSample)
            evidence.name = "Native Project menu admission sample"
            evidence.lifetime = .keepAlways
            add(evidence)
            capture("Native Project menu admission failure", app)
        }
        XCTAssertEqual(outcome, .completed)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime, deadline)
        return try XCTUnwrap(accepted, "The unique native Project menu must have two stable, visible samples")
    }

    private func launch(onToday: Bool = false, largeText: Bool = false, attributes: [String: String] = [:],
                        isolated: Bool = false, projects: [String] = []) throws -> XCUIApplication {
        let app = taskTestApplication()
        app.launchArguments += ["-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launchEnvironment["TSK_UI_DISABLE_ANIMATIONS"] = nil
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        if isolated {
            XCTAssertEqual(ProcessInfo.processInfo.environment["TSK_UI_ISOLATED_SIMULATOR"], "1")
            app.launchEnvironment["TSK_UI_ISOLATED_SIMULATOR"] = "1"
        }
        var task = ["description": "Prepare the release", "status": "pending", "project": "Release"]
        if onToday { task["scheduled"] = "1792144800" }
        task.merge(attributes) { _, seeded in seeded }
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            task["description"] = String(repeating: "Review the release and accessibility findings with the product team. ", count: 16)
        }
        var records = [taskID: task, "A0000000-0000-0000-0000-000000000002": ["description": "Review accessibility findings", "status": "pending"]]
        if onToday {
            records["A0000000-0000-0000-0000-000000000002"]?["scheduled"] = "1792144740"
        }
        for (index, project) in projects.enumerated() {
            records[String(format: "B0000000-0000-0000-0000-%012d", index)] = ["description": project, "status": "completed", "project": project]
        }
        if largeText {
            for index in 1...5 {
                records[String(format: "90000000-0000-0000-0000-%012d", index)] = ["description": "Earlier task \(index) with a longer title to fill the list", "status": "pending"]
            }
        }
        try seedTaskRecords(records, in: app)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20))
        if !onToday { selectAllTasks(app) }
        return app
    }

    private func tapOutsideParameter(_ app: XCUIApplication) throws {
        let frame = app.frame
        let top = max(frame.minY, app.navigationBars.allElementsBoundByIndex.map(\.frame.maxY).max() ?? frame.minY)
        var bottom = min(frame.maxY, taskContentBottom(app))
        if app.keyboards.firstMatch.exists { bottom = min(bottom, app.keyboards.firstMatch.frame.minY) }
        let visible = CGRect(x: frame.minX, y: top, width: frame.width, height: max(0, bottom - top))
        let picker = app.descendants(matching: .any)["row-parameter-picker"].firstMatch.frame.intersection(visible)
        let regions = [
            CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: max(0, picker.minY - visible.minY)),
            CGRect(x: visible.minX, y: picker.maxY, width: visible.width, height: max(0, visible.maxY - picker.maxY)),
            CGRect(x: visible.minX, y: visible.minY, width: max(0, picker.minX - visible.minX), height: visible.height),
            CGRect(x: picker.maxX, y: visible.minY, width: max(0, visible.maxX - picker.maxX), height: visible.height)
        ].filter { !$0.isEmpty && !$0.isNull }
        let target = try XCTUnwrap(regions.max { $0.width * $0.height < $1.width * $1.height })
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: target.midX - frame.minX, dy: target.midY - frame.minY)).tap()
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Row editor " + name; shot.lifetime = .keepAlways; add(shot)
    }
}
