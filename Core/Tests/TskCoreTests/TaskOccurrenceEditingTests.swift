import Foundation
import Testing
@testable import TskCore

@Test func frequencyFromAnyOccurrenceStartsAtNextUpcomingSeriesPosition() async throws {
    let template = TaskRecord(id: UUID(), attributes: [
        "status": "recurring", "description": "Series", "mask": "-+--", "due": "1000",
        "recur": "daily", "scheduled": "900", "wait": "950", "until": "3000000"
    ])
    let first = TaskRecord(id: UUID(), attributes: ["status": "pending", "parent": template.id.uuidString, "imask": "0", "due": "900000", "description": "Earlier"])
    let history = TaskRecord(id: UUID(), attributes: ["status": "completed", "parent": template.id.uuidString, "imask": "1", "due": "87400"])
    let next = TaskRecord(id: UUID(), attributes: ["status": "pending", "parent": template.id.uuidString, "imask": "2", "due": "173800", "scheduled": "173200", "description": "Next"])
    let later = TaskRecord(id: UUID(), attributes: ["status": "pending", "parent": template.id.uuidString, "imask": "3", "due": "100000", "tsk_deadline_precision": "v1:100000:untimed", "description": "Later"])
    let replica = OccurrenceReplica(records: [template, first, history, next, later])
    let manager = TaskManager(replica: replica, now: { Date(timeIntervalSince1970: 120000) })
    let current = try await manager.currentSeriesUpcomingDates(from: history.id, generatorTimeZone: "UTC")
    #expect(current.map(\.timeIntervalSince1970) == [173800, 346600, 433000, 519400])
    #expect(try await manager.currentSeriesUpcomingDates(from: template.id, generatorTimeZone: "UTC") == current)
    for selected in [first, history, later, template] {
        let preview = try await manager.previewSeriesFrequency(from: selected.id, recurrence: "weekly", generatorTimeZone: "UTC")
        #expect(preview.affected.map(\.id) == [next.id, later.id])
        #expect(preview.successor.attributes["due"] == "173800")
        #expect(preview.successor.attributes["scheduled"] == "173700")
        #expect(preview.successor.attributes["wait"] == "173750")
        #expect(preview.successor.attributes["until"] == "3000000")
        #expect(preview.moved.map { $0.attributes["due"] } == ["173800", "778600"])
        #expect(preview.moved[0].attributes["scheduled"] == "173200")
        #expect(preview.moved[1].attributes["tsk_deadline_precision"] == "v1:778600:untimed")
        #expect(preview.nextGeneratorDue.timeIntervalSince1970 == 1383400)
        #expect(preview.upcomingDates.map(\.timeIntervalSince1970) == [173800, 778600, 1383400, 1988200])
    }
    #expect(await replica.batches == 0)
    let preview = try await manager.previewSeriesFrequency(from: history.id, recurrence: "weekly", generatorTimeZone: "UTC")
    let successor = try await manager.applySeriesTransition(preview)
    #expect(try await manager.task(id: first.id) == first)
    #expect(try await manager.task(id: history.id) == history)
    #expect(try await manager.task(id: template.id).attributes["mask"] == "-+XX")
    #expect(successor.attributes["mask"] == "--")
    #expect(try await manager.task(id: later.id).attributes["imask"] == "1")
    #expect(try await manager.tasks().count == 6)
}

@Test func occurrenceRowScopesFollowPositionsAndKeepScheduledLocal() async throws {
    let template = TaskRecord(id: UUID(), attributes: ["status": "recurring", "description": "Template", "mask": "--+-", "due": "1000", "recur": "daily", "scheduled": "900"])
    func child(_ index: Int, due: String, scheduled: String, completed: Bool = false) -> TaskRecord {
        TaskRecord(id: UUID(), attributes: [
            "status": completed ? "completed" : "pending", "description": "Occurrence \(index)",
            "parent": template.id.uuidString, "imask": String(index), "due": due, "scheduled": scheduled,
            "annotation_12": index == 3 ? "Locally edited shared note" : "Shared note", "tag_own": ""
        ])
    }
    let earlier = child(0, due: "1000", scheduled: "9000")
    let selected = child(1, due: "87300", scheduled: "7000")
    let history = child(2, due: "173800", scheduled: "8000", completed: true)
    let following = child(3, due: "260200", scheduled: "500")
    let replica = OccurrenceReplica(records: [template, earlier, selected, following, history])
    let manager = TaskManager(replica: replica, now: { Date(timeIntervalSince1970: 100) })

    var draft = TaskRowDraft(task: selected)
    draft.taskDraft.plannedDate = Date(timeIntervalSince1970: 6000)
    #expect(try !draft.hasSeriesChanges)
    draft.taskDraft.description = "Only selected"
    #expect(try draft.hasSeriesChanges)
    let one = try await manager.updateRow(draft)
    #expect(one.description == "Only selected")
    #expect(one.attributes["scheduled"] == "6000")
    #expect(try await manager.task(id: following.id) == following)
    #expect(try await manager.task(id: template.id) == template)

    draft = TaskRowDraft(task: one)
    draft.taskDraft.description = "From here"
    draft.taskDraft.attributes["annotation_12"] = nil
    draft.noteInput = "New note"
    draft.taskDraft.plannedDate = Date(timeIntervalSince1970: 4000)
    draft.taskDraft.deadline = Date(timeIntervalSince1970: 87400)
    let before = try await manager.tasks()
    await replica.rejectNextUpdate()
    await #expect(throws: (any Error).self) { try await manager.updateRow(draft, includingFollowingOccurrences: true) }
    #expect(try await manager.tasks() == before)
    let updated = try await manager.updateRow(draft, includingFollowingOccurrences: true)
    #expect(updated.attributes["scheduled"] == "4000")
    #expect(updated.attributes["due"] == "87400")
    for (record, due) in [(template, "1100"), (following, "260300")] {
        let saved = try await manager.task(id: record.id)
        #expect(saved.description == "From here")
        #expect(saved.attributes["scheduled"] == record.attributes["scheduled"])
        #expect(saved.attributes["due"] == due)
        #expect(saved.annotations.map(\.text) == ["New note"])
        #expect(saved.attributes["mask"] == record.attributes["mask"])
        #expect(saved.attributes["imask"] == record.attributes["imask"])
    }
    #expect(try await manager.task(id: earlier.id) == earlier)
    #expect(try await manager.task(id: history.id) == history)
}

@Test func occurrenceDeadlineScopeShiftsCalendarDaysAcrossDaylightSaving() async throws {
    let formatter = ISO8601DateFormatter()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    func date(_ value: String) throws -> Date { try #require(formatter.date(from: value)) }
    let initial = try date("2027-03-27T23:00:00Z")
    let following = try date("2027-03-30T12:00:00Z")
    func deadline(_ due: Date, hasTime: Bool) -> TaskAttributes {
        var draft = TaskDraft(description: "Series")
        draft.setDateIntent(.init(date: due, hasTime: hasTime), for: .deadline)
        return draft.attributes
    }
    let parent = UUID()
    var template = deadline(initial, hasTime: false)
    template["status"] = "recurring"
    template["mask"] = "--"
    var first = deadline(initial, hasTime: false)
    first["status"] = "pending"; first["parent"] = parent.uuidString; first["imask"] = "0"
    var second = deadline(following, hasTime: true)
    second["status"] = "pending"; second["parent"] = parent.uuidString; second["imask"] = "1"
    let selected = TaskRecord(id: UUID(), attributes: first)
    let later = TaskRecord(id: UUID(), attributes: second)
    let replica = OccurrenceReplica(records: [TaskRecord(id: parent, attributes: template), selected, later])
    let clock = try date("2027-03-01T00:00:00Z")
    let manager = TaskManager(replica: replica, now: { clock }, calendar: calendar)
    var draft = TaskRowDraft(task: selected)
    draft.taskDraft.setDateIntent(.init(date: try date("2027-03-29T22:00:00Z"), hasTime: false), for: .deadline)
    _ = try await manager.updateRow(draft, includingFollowingOccurrences: true)
    let saved = try await manager.task(id: later.id)
    let expectedDeadline = try date("2027-04-01T12:00:00Z")
    #expect(saved.deadline == expectedDeadline)
    #expect(saved.dateIntent(for: .deadline, calendar: calendar)?.hasTime == true)
}

@Test func occurrenceScopedEditsKeepRolloverMetadataLocalToScheduled() async throws {
    let template = TaskRecord(id: UUID(), attributes: [
        "status": "recurring", "description": "Series", "due": "1000", "mask": "--"
    ])
    let rollover = TaskScheduledDate.rolloverAttribute
    func child(_ position: String, due: String) -> TaskRecord {
        TaskRecord(id: UUID(), attributes: [
            "status": "pending", "description": "Occurrence", "parent": template.id.uuidString,
            "imask": position, "due": due, "scheduled": "500", rollover: "500"
        ])
    }
    let selected = child("0", due: "1000")
    let following = child("1", due: "87400")
    let manager = TaskManager(replica: OccurrenceReplica(records: [template, selected, following]), now: { Date(timeIntervalSince1970: 100) })

    var draft = TaskRowDraft(task: selected)
    draft.taskDraft.plannedDate = Date(timeIntervalSince1970: 600)
    #expect(try !draft.hasSeriesChanges)
    draft.taskDraft.description = "From here"
    let saved = try await manager.updateRow(draft, includingFollowingOccurrences: true)
    let later = try await manager.task(id: following.id)
    #expect(saved.attributes[rollover] == nil)
    #expect(later.description == "From here")
    #expect(later.attributes["scheduled"] == "500")
    #expect(later.attributes[rollover] == "500")
}

@Test func seriesEditIdentifiesCompletedHistoryStillMarkedPendingWithoutWriting() async throws {
    let parent = UUID()
    let template = TaskRecord(id: parent, attributes: ["status": "recurring", "mask": "++--"])
    let history = TaskRecord(id: UUID(), attributes: ["status": "completed", "parent": parent.uuidString, "imask": "2", "due": "100"])
    let selected = TaskRecord(id: UUID(), attributes: ["status": "pending", "parent": parent.uuidString, "imask": "3", "due": "200", "description": "Original"])
    let replica = OccurrenceReplica(records: [template, history, selected])
    let manager = TaskManager(replica: replica)
    var draft = TaskRowDraft(task: selected)
    draft.taskDraft.description = "Revised"
    do {
        _ = try await manager.updateRow(draft, includingFollowingOccurrences: true)
        Issue.record("Expected a status mismatch")
    } catch {
        #expect(error.localizedDescription.contains("Occurrence 3 is completed"))
        #expect(error.localizedDescription.contains("template marks it as pending"))
        #expect(error.localizedDescription.contains("Sync"))
    }
    #expect(await replica.batches == 0)
}
