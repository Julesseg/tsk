import Foundation
import Testing
@testable import TskCore

struct TaskNotificationTests {
    @Test func sharedTimeAlertsEachUntimedTaskOnItsScheduledDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let formatter = ISO8601DateFormatter()
        let now = try #require(formatter.date(from: "2030-03-09T12:00:00Z"))
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: now))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let todayAlert = try #require(formatter.date(from: "2030-03-09T13:15:00Z"))
        let tomorrowAlert = try #require(formatter.date(from: "2030-03-10T12:15:00Z"))
        let laterDeadline = todayAlert.addingTimeInterval(1_800)

        func task(_ title: String, scheduled: Date? = nil, hasTime: Bool = false, deadline: Date? = nil,
                  status: String = "pending") -> TaskRecord {
            var draft = TaskDraft(attributes: ["description": title, "status": status])
            if let scheduled { draft.setScheduled(.init(date: scheduled, hasTime: hasTime)) }
            if let deadline { draft.setDateIntent(.init(date: deadline, hasTime: true), for: .deadline) }
            return TaskRecord(id: UUID(), attributes: draft.attributes)
        }

        let first = task("Send draft", scheduled: now, deadline: laterDeadline)
        let second = task("Read notes", scheduled: now)
        let future = task("Review plan", scheduled: tomorrow, deadline: yesterday)
        let timed = task("Call team", scheduled: laterDeadline, hasTime: true)
        let coincident = task("Submit form", scheduled: now, deadline: todayAlert)
        let tasks = [first, second, future, timed, coincident, task("Earlier", scheduled: yesterday),
                     task("Deadline only", deadline: yesterday), task("Unscheduled"),
                     task("Completed", scheduled: now, status: "completed"),
                     task("Deleted", scheduled: now, status: "deleted")]

        func plan(time: DateComponents? = DateComponents(hour: 8, minute: 15), at instant: Date? = nil) -> TaskNotificationPlan {
            TaskNotificationPlan(tasks: tasks, at: instant ?? now, calendar: calendar, untimedTaskTime: time)
        }

        let enabled = plan()
        #expect(enabled.untimedTaskAlerts.map(\.fireDate) == [todayAlert, todayAlert, tomorrowAlert])
        #expect(Set(enabled.untimedTaskAlerts.map(\.taskID)) == [first.id, second.id, future.id])
        #expect(Set(enabled.untimedTaskAlerts.map(\.title)) == ["Send draft", "Read notes", "Review plan"])
        #expect(Set(enabled.taskAlerts.map(\.taskID)) == [first.id, timed.id, coincident.id])
        #expect(plan(time: nil).untimedTaskAlerts.isEmpty)
        #expect(plan(time: nil).taskAlerts.map(\.fireDate) == enabled.taskAlerts.map(\.fireDate))
        #expect(plan(at: todayAlert).untimedTaskAlerts.map(\.taskID) == [future.id])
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
