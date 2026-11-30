import Foundation
import Testing
@testable import TskCore

struct TaskNotificationTests {
    @Test func dailySummaryUsesUnfinishedTodayWorkAndLocalTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let now = try #require(calendar.date(from: DateComponents(year: 2030, month: 3, day: 9, hour: 7)))
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: now))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))

        func task(scheduled: Date? = nil, deadline: Date? = nil, status: String = "pending") -> TaskRecord {
            var draft = TaskDraft(attributes: ["status": status])
            if let scheduled { draft.setScheduled(.init(date: scheduled, hasTime: true)) }
            if let deadline { draft.setDateIntent(.init(date: deadline, hasTime: false), for: .deadline) }
            return TaskRecord(id: UUID(), attributes: draft.attributes)
        }

        func plan(_ tasks: [TaskRecord], time: DateComponents? = DateComponents(hour: 8, minute: 15), at instant: Date? = nil) -> TaskNotificationPlan {
            TaskNotificationPlan(tasks: tasks, at: instant ?? now, calendar: calendar, todaySummaryTime: time)
        }

        let carryover = task(scheduled: yesterday)
        let deadlineFallback = task(deadline: yesterday)
        let rescheduled = task(scheduled: tomorrow, deadline: yesterday)
        let completed = task(scheduled: now, status: "completed")
        let deleted = task(scheduled: now, status: "deleted")
        let formatter = ISO8601DateFormatter()
        let todaySummary = try #require(formatter.date(from: "2030-03-09T13:15:00Z"))
        let tomorrowSummary = try #require(formatter.date(from: "2030-03-10T12:15:00Z"))

        let disabled = plan([carryover, rescheduled], time: nil)
        #expect(disabled.todaySummaries.isEmpty)
        #expect(disabled.taskAlerts.map(\.taskID) == [rescheduled.id])
        #expect(plan([completed, deleted, task()]).todaySummaries.isEmpty)
        #expect(plan([rescheduled]).todaySummaries.first == tomorrowSummary)
        #expect(plan([deadlineFallback]).todaySummaries.first == todaySummary)
        #expect(plan([carryover]).todaySummaries.first == todaySummary)
        let combined = plan([carryover, deadlineFallback, rescheduled])
        #expect(Array(combined.todaySummaries.prefix(2)) == [todaySummary, tomorrowSummary])
        #expect(combined.todaySummaries.count == 7)
        #expect(combined.taskAlerts.map(\.taskID) == [rescheduled.id])
        #expect(plan([carryover], at: todaySummary).todaySummaries.first == tomorrowSummary)
    }

    @Test func onlyFutureTimedDatesOnActionableTasksProduceNotifications() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = Date(timeIntervalSince1970: 1_893_456_000)
        let morning = midnight.addingTimeInterval(3_600)
        let later = morning.addingTimeInterval(3_600)
        let now = midnight.addingTimeInterval(-1)

        func task(_ scheduled: TaskScheduledDate?, _ deadline: TaskScheduledDate?, status: String = "pending") -> TaskRecord {
            var draft = TaskDraft(attributes: ["description": "Review draft", "status": status])
            draft.setScheduled(scheduled)
            draft.setDateIntent(deadline, for: .deadline)
            return TaskRecord(id: UUID(), attributes: draft.attributes)
        }

        let untimed = TaskScheduledDate(date: midnight, hasTime: false)
        let timedMidnight = TaskScheduledDate(date: midnight, hasTime: true)
        let timedMorning = TaskScheduledDate(date: morning, hasTime: true)
        let scheduledOnly = task(timedMidnight, untimed)
        let deadlineOnly = task(untimed, timedMorning)
        let both = task(timedMorning, .init(date: later, hasTime: true))
        let coincident = task(timedMorning, timedMorning)
        let untimedOnly = task(untimed, untimed)
        let past = task(.init(date: now, hasTime: true), .init(date: now.addingTimeInterval(-1), hasTime: true))
        let completed = task(timedMorning, timedMorning, status: "completed")
        let deleted = task(timedMorning, timedMorning, status: "deleted")
        let template = task(timedMorning, timedMorning, status: "recurring")

        let notifications = TaskNotification.upcoming(for: [both, coincident, untimedOnly, past, completed, deleted, template, deadlineOnly, scheduledOnly], at: now, calendar: calendar)

        #expect(notifications.map(\.fireDate) == [midnight, morning, morning, morning, later])
        #expect(notifications.filter { $0.taskID == scheduledOnly.id }.map(\.fireDate) == [midnight])
        #expect(notifications.filter { $0.taskID == deadlineOnly.id }.map(\.fireDate) == [morning])
        #expect(notifications.filter { $0.taskID == both.id }.map(\.fireDate) == [morning, later])
        #expect(notifications.filter { $0.taskID == coincident.id }.map(\.fireDate) == [morning])
        #expect(notifications.allSatisfy { $0.title == "Review draft" })
    }

    @Test func usesExistingDatePrecisionForLegacyTasks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = Date(timeIntervalSince1970: 1_893_456_000)
        let morning = midnight.addingTimeInterval(3_600)
        let task = TaskRecord(id: UUID(), attributes: [
            "status": "pending", "scheduled": "1893456000", "due": "1893456000",
        ])
        let edited = TaskRecord(id: UUID(), attributes: [
            "status": "pending", "scheduled": "1893459600", "due": "1893456000",
            "tsk_deadline_precision": "v1:1893456000:untimed",
        ])

        #expect(TaskNotification.upcoming(for: [task, edited], at: midnight.addingTimeInterval(-1), calendar: calendar).map(\.fireDate) == [midnight, morning])
    }
}
