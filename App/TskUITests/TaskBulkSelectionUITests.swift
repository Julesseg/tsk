import UIKit
import XCTest

@MainActor final class TaskBulkSelectionUITests: XCTestCase {
    private let first = "A0000000-0000-0000-0000-000000000001"
    private let second = "A0000000-0000-0000-0000-000000000002"
    private let third = "A0000000-0000-0000-0000-000000000003"

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testScheduledSlotSelectsOnTouchDownAndSweepsWithoutMovingRows() throws {
        let app = try launch(animationsEnabled: true, plannerSlots: true)
        let firstRow = app.buttons["task-" + first]
        let thirdRow = app.buttons["task-" + third]
        XCTAssertEqual(firstRow.label, "Carried timed work, Work")
        XCTAssertEqual(thirdRow.label, "Overdue deadline only, Deadline Yesterday")
        let firstSlot = scheduledSlot(first, app: app)
        let count = app.buttons["task-selection-apply"]
        let list = app.collectionViews["task-list"]
        let pill = app.buttons["planner-date-pill"]
        let untimed = "A0000000-0000-0000-0000-000000000004"
        touchScheduledSlot(untimed, app: app)
        XCTAssertEqual(count.label, "1 selected")
        let day = try XCTUnwrap(pill.value as? String)
        let today = Date(timeIntervalSince1970: try XCTUnwrap(TimeInterval(day)))
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        pill.tap()
        pressTaskControl(app.buttons["planner-date-\(Int(tomorrow.timeIntervalSince1970))"], forDuration: 0.15, app: app)
        XCTAssertTrue(count.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["task-" + untimed].waitForNonExistence(timeout: 5))
        assertPlannerDay(day, app: app)

        XCTAssertTrue(firstRow.waitForExistence(timeout: 10))
        let rowFrames = [firstRow, thirdRow].map(\.frame)
        let start = firstSlot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let last = scheduledSlot("A0000000-0000-0000-0000-000000000027", app: app)
        let end = start.withOffset(CGVector(dx: 0, dy: last.frame.midY - firstSlot.frame.midY))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertEqual(count.label, "3 selected")
        let data = try XCTUnwrap((count.value as? String)?.data(using: .utf8))
        let proof = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(proof["selectedWhileTouchDown"] as? Bool, true)
        XCTAssertEqual(proof["maximumSelectedWhileTouchDown"] as? Int, 3)
        XCTAssertEqual(proof["scrollingDisabled"] as? Bool, true)
        XCTAssertEqual(proof["offsetsStable"] as? Bool, true)
        XCTAssertEqual(proof["rowsStable"] as? Bool, true)
        XCTAssertEqual([firstRow, thirdRow].map(\.frame), rowFrames)
        end.press(forDuration: 0.02, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0)
        XCTAssertTrue(count.waitForNonExistence(timeout: 5))
        XCTAssertEqual([firstRow, thirdRow].map(\.frame), rowFrames)
        let scrollStart = list.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.7))
        let scrollEnd = scrollStart.withOffset(CGVector(dx: 0, dy: -240))
        scrollStart.press(forDuration: 0.05, thenDragTo: scrollEnd, withVelocity: .slow, thenHoldForDuration: 0)
        let scrolled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !firstRow.exists || firstRow.frame.minY < rowFrames[0].minY
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [scrolled], timeout: 5), .completed, "Scrolling resumes after release")
    }

    func testOrganizeSelectedTasksAndRetainVisibleSelection() async throws {
        let app = try launch(animationsEnabled: true)
        selectPair(app)
        let sheet = app.scrollViews["planner-sheet-content"]
        let compactFrame = sheet.frame
        app.buttons["selection-tags"].tap()
        let search = app.textFields["selection-tag-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(sheet.frame, compactFrame)
        replaceTaskText(search, with: "next")
        XCTAssertTrue(sheet.exists)
        app.buttons["Add tag"].tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 5))
        XCTAssertEqual(sheet.frame, compactFrame)
        app.buttons["selection-project"].tap()
        XCTAssertTrue(app.buttons["Archived projects"].waitForExistence(timeout: 5))
        app.buttons["project-Work.Dispatch"].tap()
        let apply = app.buttons["task-selection-apply"]
        XCTAssertEqual(apply.label, "Apply to 2")
        apply.tap()
        XCTAssertTrue(apply.wait(for: \.label, toEqual: "2 selected", timeout: 5))
        let saved = try await storedTasks(app, checkpoint: "organized")
        for id in [first, second] {
            XCTAssertEqual(app.buttons["complete-task-row-" + id].value as? String, "Selected")
            XCTAssertEqual(saved[id]?["project"], "Work.Dispatch")
            XCTAssertEqual(saved[id]?["tag_next"], "")
        }
    }

    func testEditScheduledAndDeadlineTimesForSelectedTasks() throws {
        let app = try launch(animationsEnabled: true)
        selectPair(app)
        let sheet = app.scrollViews["planner-sheet-content"]
        let compactFrame = sheet.frame
        for field in ["scheduled", "deadline"] {
            app.buttons["selection-" + field].tap()
            XCTAssertEqual(sheet.frame, compactFrame)
            let toggle = app.switches["selection-set-time"].firstMatch
            let switchFrame = toggle.frame
            let time = app.datePickers["selection-time-picker"]
            XCTAssertFalse(time.exists)
            let thumb = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            let end = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
            thumb.press(forDuration: 0.15, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            XCTAssertTrue(time.waitForExistence(timeout: 10))
            XCTAssertEqual(toggle.value as? String, "1")
            XCTAssertEqual(toggle.frame, switchFrame)
            time.buttons.firstMatch.tap()
            let minutes = app.pickerWheels.element(boundBy: 1)
            XCTAssertTrue(minutes.waitForExistence(timeout: 5))
            XCTAssertEqual(sheet.frame, compactFrame)
            minutes.adjust(toPickerWheelValue: "01")
            let picker = app.otherElements["selection-date-picker"]
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS ':01'"), object: picker)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
            let staged = try XCTUnwrap(picker.value as? String)
            picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
            XCTAssertTrue(minutes.waitForNonExistence(timeout: 5))
            XCTAssertEqual(picker.value as? String, staged)
            app.buttons["close-selection-date"].tap()
            XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
            XCTAssertEqual(sheet.frame, compactFrame)
        }
    }

    func testBulkDateFailureRetainsPendingOperationAndEverySelectedTask() throws {
        let app = try launch(invalidOccurrence: true)
        selectPair(app)
        let scheduled = app.buttons["selection-scheduled"]
        scheduled.tap()
        app.buttons["selection-date-remove"].tap()
        app.buttons["close-selection-date"].tap()
        let apply = app.buttons["task-selection-apply"]
        apply.tap()
        let error = app.staticTexts["task-selection-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.isHittable)
        XCTAssertEqual(apply.label, "Apply to 2")
        XCTAssertEqual(scheduled.value as? String, "Modified")
        for id in [first, second] {
            XCTAssertEqual(app.buttons["complete-task-row-" + id].value as? String, "Selected")
        }
    }

    func testSelectionPickerValueChangesKeepQuickActionsStationary() throws {
        let app = try launch(animationsEnabled: true, motionProbe: true)
        selectPair(app)
        app.buttons["selection-scheduled"].tap()
        let probe = app.otherElements["selection-picker-motion"]
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        func proof() -> [String: Any] {
            guard let value = probe.value as? String, let data = value.data(using: .utf8),
                  let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return result
        }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in proof()["ready"] as? Bool == true }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        app.datePickers["scheduled-picker"].buttons["Sunday, October 18"].tap()
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in proof()["settled"] as? Bool == true }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
        XCTAssertLessThanOrEqual(try XCTUnwrap(proof()["maximumVerticalDrift"] as? Double), 1)
    }

    func testPlannerInteractionFrameIntervals() throws {
        let app = try launch(animationsEnabled: true, plannerSlots: true, frameProbe: true)
        let pill = app.buttons["planner-date-pill"]
        let list = app.collectionViews["task-list"]
        let count = app.buttons["task-selection-apply"]
        let picker = app.otherElements["selection-date-picker"]
        let calendar = app.otherElements["planner-month-calendar"]
        let day = try XCTUnwrap(pill.value as? String)
        let today = Date(timeIntervalSince1970: try XCTUnwrap(TimeInterval(day)))
        let nextDay = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
        let probe = app.descendants(matching: .any)["planner-frame-probe"].firstMatch
        XCTAssertTrue(probe.exists)
        func now() -> Int { Int((CACurrentMediaTime() * 1000).rounded()) }
        func record(_ name: String, afterRelease: Int? = 350, _ action: () -> Void) throws {
            let start = now()
            action()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
            let end = now()
            let raw = try XCTUnwrap(probe.value as? String)
            let sections = raw.components(separatedBy: "|")
            let samples = sections[0].split(separator: " ").compactMap { Int($0) }
            let touches = try XCTUnwrap(sections.last).split(separator: " ").compactMap { Int($0) }
            XCTAssertEqual(touches.count % 2, 0)
            XCTAssertGreaterThan(try XCTUnwrap(samples.first), start)
            XCTAssertEqual(samples.count % 2, 1)
            let gaps = stride(from: 1, to: samples.count, by: 2).compactMap { index in
                (start...end).contains(samples[index]) ? samples[index + 1] : nil
            }
            let excess = gaps.reduce(0) { $0 + $1 - 17 }
            let summary = "PLANNER-FRAMES \(name) elapsed=\(end - start) gaps=\(gaps.count) excessMs=\(excess) maxMs=\(gaps.max() ?? 0)"
            guard let afterRelease else { print(summary); return }
            var touchWindows: [Range<Int>] = []
            for index in stride(from: 0, to: touches.count, by: 2) where (start..<end).contains(touches[index]) {
                let lower = max(touches[index], touchWindows.last?.upperBound ?? start)
                let upper = min(end, touches[index + 1] + afterRelease)
                if lower < upper { touchWindows.append(lower..<upper) }
            }
            XCTAssertFalse(touchWindows.isEmpty)
            var touchExcess = 0
            var touchMax = 0
            for index in stride(from: 1, to: samples.count, by: 2) {
                let late = (samples[index] - samples[index + 1] + 17)..<samples[index]
                for window in touchWindows where late.overlaps(window) {
                    touchExcess += late.clamped(to: window).count
                    touchMax = max(touchMax, samples[index + 1])
                }
            }
            print("\(summary) touchExcessMs=\(touchExcess) touchMaxMs=\(touchMax)")
        }

        let firstRow = app.buttons["task-" + first]
        let navigationOnly = ProcessInfo.processInfo.environment["TSK_PLANNER_NAVIGATION_BENCHMARK"] == "1"
        let measureRows = !navigationOnly && ProcessInfo.processInfo.environment["TSK_PLANNER_ROW_BENCHMARK"] == "1"
        for iteration in 0..<(navigationOnly ? 5 : 3) {
            if !navigationOnly {
                let top = firstRow.frame.minY
                let lower = list.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.7))
                let upper = lower.withOffset(CGVector(dx: 0, dy: -240))
                try record("scroll") {
                    lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.2)
                    XCTAssertTrue(!firstRow.exists || firstRow.frame.minY < top - 4, "The scroll sample must move the list")
                    upper.press(forDuration: 0.05, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0)
                }
                XCTAssertTrue(scheduledSlot(first, app: app).isHittable)
            }
            try record("pages") {
                let center = pill.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: -155, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
                assertPlannerDay(String(Int(nextDay.timeIntervalSince1970)), app: app)
                center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 155, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
                assertPlannerDay(day, app: app)
            }
            if measureRows {
                try record("expand") { firstRow.tap() }
                XCTAssertTrue(app.descendants(matching: .any)["task-row-editor"].firstMatch.waitForExistence(timeout: 5))
                try record("collapse") { closeTaskRow(app) }
                XCTAssertTrue(firstRow.waitForExistence(timeout: 5))

                let id = timedID(10 + iteration)
                try record("complete", afterRelease: 2100) {
                    app.buttons["complete-task-row-" + id].tap()
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.6))
                }
                XCTAssertTrue(app.buttons["completed-task-row-" + id].waitForExistence(timeout: 5))

                let moving = app.buttons["task-" + timedID(5 + iteration)]
                let neighbor = app.buttons["task-" + timedID(8)]
                XCTAssertLessThan(moving.frame.midY, neighbor.frame.midY)
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let from = origin.withOffset(CGVector(dx: moving.frame.midX, dy: moving.frame.midY))
                let to = origin.withOffset(CGVector(dx: neighbor.frame.midX, dy: neighbor.frame.maxY))
                try record("drag", afterRelease: nil) {
                    from.press(forDuration: 1, thenDragTo: to, withVelocity: 80, thenHoldForDuration: 0.5)
                }
                XCTAssertGreaterThan(moving.frame.midY, neighbor.frame.midY)
                continue
            }
            try record("pill") {
                let start = pill.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -180)), withVelocity: .slow, thenHoldForDuration: 0)
                XCTAssertTrue(calendar.waitForExistence(timeout: 5))
                pill.tap()
            }
            XCTAssertTrue(calendar.waitForNonExistence(timeout: 5))
            assertPlannerDay(day, app: app)
            if navigationOnly { continue }
            let start = scheduledSlot(first, app: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = scheduledSlot(third, app: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            try record("selection") { start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2) }
            XCTAssertEqual(count.label, "2 selected")
            try record("scheduled") {
                app.buttons["selection-scheduled"].tap()
                XCTAssertTrue(picker.waitForExistence(timeout: 5))
                app.buttons["close-selection-date"].tap()
            }
            XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
            app.buttons["cancel-task-selection"].tap()
        }
    }

    private func timedID(_ index: Int) -> String {
        String(format: "A0000000-0000-0000-0000-%012d", index)
    }

    private func selectPair(_ app: XCUIApplication) {
        touchScheduledSlot(first, app: app)
        touchScheduledSlot(second, app: app)
        XCTAssertTrue(app.buttons["task-selection-apply"].wait(for: \.label, toEqual: "2 selected", timeout: 5))
    }

    private func launch(invalidOccurrence: Bool = false, animationsEnabled: Bool = false, motionProbe: Bool = false, plannerSlots: Bool = false, frameProbe: Bool = false) throws -> XCUIApplication {
        let app = taskTestApplication()
        app.launchArguments += ["-AppleLocale", "en_US", "-AppleLanguages", "(en)"]
        app.launchEnvironment["TSK_TEST_REPLICA_NAME"] = UUID().uuidString
        app.launchEnvironment["TSK_TEST_NOW"] = "1792144800"
        app.launchEnvironment["TSK_TEST_CALENDAR_PRESENTATION"] = "empty"
        if frameProbe {
            app.launchEnvironment["TSK_TEST_PLANNER_FRAMES"] = "1"
            app.launchEnvironment["TSK_UI_ISOLATED_SIMULATOR"] = "1"
        }
        if plannerSlots && !frameProbe { app.launchEnvironment["TSK_TEST_SELECTION_GESTURE"] = "1" }
        if motionProbe { app.launchEnvironment["TSK_TEST_SELECTION_MOTION"] = "1" }
        if animationsEnabled { app.launchEnvironment["TSK_UI_DISABLE_ANIMATIONS"] = "0" }
        var records: [[String: Any]] = []
        func add(_ id: String, _ attributes: [String: String]) {
            records.append(["id": id, "attributes": attributes.map { ["key": $0.key, "value": $0.value] }])
        }
        var attributes = ["description": "First selection task", "status": "pending", "scheduled": "1792231200", "due": "1792238400"]
        if invalidOccurrence {
            attributes["parent"] = "B0000000-0000-0000-0000-000000000001"
            attributes["imask"] = "0"
            add(attributes["parent"]!, ["status": "recurring", "mask": "?", "description": "Malformed series"])
        }
        if plannerSlots {
            let calendar = Calendar.current
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 1792144800))
            let yesterday = calendar.date(byAdding: .day, value: -1, to: day)!
            let older = calendar.date(byAdding: .day, value: -1, to: yesterday)!
            func timestamp(_ date: Date) -> String { String(Int(date.timeIntervalSince1970)) }
            add(first, ["description": "Carried timed work", "status": "pending", "project": "Work", "scheduled": timestamp(older.addingTimeInterval(36_000))])
            add(second, ["description": "Carried untimed work", "status": "pending", "scheduled": timestamp(yesterday)])
            add(third, ["description": "Overdue deadline only", "status": "pending", "due": timestamp(yesterday.addingTimeInterval(72_000))])
            add("A0000000-0000-0000-0000-000000000004", ["description": "Untimed today", "status": "pending", "scheduled": timestamp(day)])
            add("A0000000-0000-0000-0000-000000000027", ["description": "Deadline only today", "status": "pending", "due": timestamp(day.addingTimeInterval(72_000))])
            for index in 5...26 {
                add(timedID(index), [
                    "description": "Timed work \(index - 4)", "status": "pending", "scheduled": timestamp(day.addingTimeInterval(36_000 + Double(index * 60)))
                ])
            }
        } else {
            add(first, attributes)
            add(second, ["description": "Second selection task", "status": "pending"])
            add(third, ["description": "Third selection task", "status": "pending", "project": "Work.Dispatch"])
            add("A0000000-0000-0000-0000-000000000004", ["description": "Older task", "status": "completed", "project": "archive.Old"])
        }
        app.launchEnvironment["TSK_TEST_RECORDED_RECURRENCE"] = String(decoding: try JSONSerialization.data(withJSONObject: records), as: UTF8.self)
        app.launch()
        XCTAssertTrue(app.buttons["New task"].waitForExistence(timeout: 20))
        if !plannerSlots { selectAllTasks(app) }
        XCTAssertTrue(app.buttons["task-" + first].waitForExistence(timeout: 10))
        return app
    }
}
