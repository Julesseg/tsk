import Foundation
import Testing
@testable import TskCore

@Test func plannerProjectsUngeneratedPositionsOnTheirScheduledDateThroughTheFiniteEnd() async throws {
    let clock = Date(timeIntervalSince1970: 1796601600)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    func day(_ offset: Int) -> Date { clock.addingTimeInterval(Double(offset) * 86400) }
    let template = TaskRecord(id: UUID(), attributes: [
        "status": "recurring", "description": "Water plants", "due": "1797033600",
        "scheduled": "1796947200", "recur": "weekly", "mask": "-", "until": "1798243200"
    ])
    let moved = TaskRecord(id: UUID(), attributes: [
        "status": "pending", "description": "Water plants", "parent": template.id.uuidString,
        "imask": "0", "due": "1797033600", "scheduled": "1796860800"
    ])
    let replica = OccurrenceReplica(records: [template, moved])
    let manager = TaskManager(replica: replica, now: { clock }, calendar: calendar)

    let completed = TaskRecord(id: UUID(), attributes: ["status": "completed", "tsk_completion_page": TaskCompletionPlacement.dayKey(day(-1), calendar: calendar)])
    let overdue = TaskRecord(id: UUID(), attributes: ["status": "pending", "due": "1796500000"])
    let days = await manager.taskDays(in: DateInterval(start: day(-2), end: day(25)), records: [template, moved, completed, overdue])
    #expect(days == [day(-1), day(0), day(3), day(11), day(18)])

    let hourly = TaskRecord(id: UUID(), attributes: ["status": "recurring", "due": "1796601600", "recur": "1h", "until": "1796684400"])
    let interval = DateInterval(start: clock, end: day(3))
    #expect(await manager.taskDays(in: interval, records: [hourly]) == [clock, day(1)])
    #expect(await manager.plannerDay(on: clock, in: [hourly]).ghostOccurrences.count == 24)

    #expect(try await manager.dayPageSnapshot(on: day(3)).tasks == [moved])
    #expect(try await manager.dayPageSnapshot(on: day(4)).ghostOccurrences.isEmpty)
    let previews = try await manager.dayPageSnapshot(on: day(11)).ghostOccurrences
    try #require(previews.count == 1)
    let preview = try #require(previews.first)
    #expect(preview.id.templateID == template.id)
    #expect(preview.id.position == 1)
    #expect(preview.task.plannedDate == day(11))
    #expect(preview.task.deadline == day(12))
    #expect(try await manager.dayPageSnapshot(on: day(12)).ghostOccurrences.isEmpty)
    #expect(try await manager.dayPageSnapshot(on: day(25)).ghostOccurrences.map(\.id.position) == [3])
    #expect(try await manager.dayPageSnapshot(on: day(32)).ghostOccurrences.isEmpty)
    #expect(Set(try await manager.tasks().map(\.id)) == [template.id, moved.id])
}

@Test func savingGhostEditsChangesOnlyItsTemplateAndKeepsProjectedDateOffsets() async throws {
    let clock = Date(timeIntervalSince1970: 1796601600)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    func day(_ offset: Int) -> Date { clock.addingTimeInterval(Double(offset) * 86400) }
    let template = TaskRecord(id: UUID(), attributes: [
        "status": "recurring", "description": "Water plants", "due": "1797033600",
        "recur": "weekly", "mask": "-", "annotation_12": "Old note"
    ])
    let existing = TaskRecord(id: UUID(), attributes: [
        "status": "pending", "description": "Water plants", "parent": template.id.uuidString,
        "imask": "0", "due": "1797033600", "annotation_12": "Old note"
    ])
    let now = day(6)
    let manager = TaskManager(replica: OccurrenceReplica(records: [template, existing]), now: { now }, calendar: calendar)
    let snapshot = try await manager.dayPageSnapshot(on: day(19))
    let ghost = try #require(snapshot.ghostOccurrences.first)
    var draft = TaskRowDraft(ghost: ghost)
    draft.taskDraft.description = "Water balcony plants"
    draft.taskDraft.setScheduled(.init(date: day(18), hasTime: false))
    draft.taskDraft.project = "Home"
    draft.tagInput = "garden"
    draft.taskDraft.attributes["annotation_12"] = "Updated note"
    draft.noteInput = "Check soil first"

    let saved = try await manager.updateRow(draft)
    #expect(saved.id == template.id)
    #expect(saved.attributes["mask"] == "-")
    #expect(saved.plannedDate == day(4))
    #expect(saved.annotations.map(\.text) == ["Updated note", "Check soil first"])
    let siblingSnapshot = try await manager.dayPageSnapshot(on: day(11))
    let sibling = try #require(siblingSnapshot.ghostOccurrences.first?.task)
    #expect(sibling.description == "Water balcony plants")
    #expect(sibling.deadline == day(12))
    #expect(sibling.project == "Home")
    #expect(sibling.tags == ["garden"])
    #expect(try await manager.task(id: existing.id) == existing)
    #expect(Set(try await manager.tasks().map(\.id)) == [template.id, existing.id])
}

@Test func plannerInterleavesSeveralUngeneratedPositionsOnOneDayAndHonorsAChildAheadOfTheMask() async throws {
    let day = Date(timeIntervalSince1970: 1796601600)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let template = TaskRecord(id: UUID(), attributes: [
        "status": "recurring", "description": "Check sensor", "due": "3600", "recur": "6hours"
    ])
    let child = TaskRecord(id: UUID(), attributes: [
        "status": "pending", "description": "Moved check", "parent": template.id.uuidString,
        "imask": "83177", "due": "1796623200"
    ])
    let records = [template, child]
    let manager = TaskManager(replica: OccurrenceReplica(records: records), now: { day }, calendar: calendar)
    let page = await manager.plannerDay(on: day, in: records)
    #expect(page.ghostOccurrences.map(\.id.position) == [83176, 83178, 83179])
    let ghosts = page.ghostOccurrences.map { TaskPlannerDay.Row.ID.ghost($0.id) }
    try #require(ghosts.count == 3)
    #expect(page.rows(on: day, calendar: calendar).map(\.id) == [ghosts[0], .task(child.id), ghosts[1], ghosts[2]])
}

@Test func monthlyGhostsContinueAfterTheGeneratorNormalizesTheSpringClockChange() async throws {
    let formatter = ISO8601DateFormatter()
    func date(_ value: String) throws -> Date { try #require(formatter.date(from: value)) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    let first = try date("2094-02-28T01:30:00Z")
    let clock = try date("2094-03-01T10:00:00Z")
    let template = TaskRecord(id: UUID(), attributes: [
        "status": "recurring", "description": "Check sensor", "due": String(Int(first.timeIntervalSince1970)),
        "recur": "monthly", "mask": "-"
    ])
    let manager = TaskManager(replica: OccurrenceReplica(records: [template]), now: { clock }, calendar: calendar)
    let gap = try date("2094-03-28T01:30:00Z")
    let following = try date("2094-04-28T01:30:00Z")
    for (date, position) in [(gap, 1), (following, 2)] {
        let snapshot = try await manager.dayPageSnapshot(on: date)
        #expect(snapshot.ghostOccurrences.map(\.id.position) == [position])
        #expect(snapshot.ghostOccurrences.compactMap(\.task.deadline) == [date])
    }
}

@Test func monthlyGhostDeadlineEditsUseTheChosenDateOrLeaveTheTemplateUntouched() async throws {
    let formatter = ISO8601DateFormatter()
    func date(_ value: String) throws -> Date { try #require(formatter.date(from: value)) }
    let clock = try date("2027-01-01T12:00:00Z")
    let first = try date("2027-01-31T12:00:00Z")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let template = TaskRecord(id: UUID(), attributes: [
        "status": "recurring", "description": "Check sensor", "due": String(Int(first.timeIntervalSince1970)), "recur": "monthly"
    ])
    let manager = TaskManager(replica: OccurrenceReplica(records: [template]), now: { clock }, calendar: calendar)
    let february = try await manager.dayPageSnapshot(on: date("2027-02-28T12:00:00Z"))
    var draft = try TaskRowDraft(ghost: #require(february.ghostOccurrences.first))
    let target = try date("2027-02-27T12:00:00Z")
    draft.taskDraft.deadline = target
    let updated = try await manager.updateRow(draft)
    #expect(try await manager.dayPageSnapshot(on: target).ghostOccurrences.compactMap(\.task.deadline) == [target])

    let march = try await manager.dayPageSnapshot(on: date("2027-03-27T12:00:00Z"))
    var invalid = try TaskRowDraft(ghost: #require(march.ghostOccurrences.first))
    invalid.taskDraft.deadline = try date("2027-03-31T12:00:00Z")
    await #expect(throws: TaskRecurrenceError.unrepresentableProjectedDeadline) { try await manager.updateRow(invalid) }
    #expect(try await manager.tasks() == [updated])
}
