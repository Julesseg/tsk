#if canImport(UserNotifications)
import Foundation
import Testing
import TskCore
@testable import TskNative
import UserNotifications

struct TaskNotificationRequestsTests {
    @Test func registersTitleOnlyTimeSensitiveRequestsAndReconcilesChanges() throws {
        guard #available(iOS 15, macOS 12, *) else { return }
        let date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.up) + 3_600)
        let later = date.addingTimeInterval(60)
        let id = UUID()
        func notifications(title: String, date: Date) -> [TaskNotification] {
            let task = TaskRecord(id: id, attributes: [
                "description": title, "status": "pending", "due": String(Int(date.timeIntervalSince1970)),
            ])
            return TaskNotification.upcoming(for: [task], at: date.addingTimeInterval(-3_600))
        }

        let original = notifications(title: "Send draft", date: date)
        let initial = TaskNotificationRequests(notifications: original, pending: [])
        let request = try #require(initial.additions.first)
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        #expect(initial.additions.count == 1)
        #expect(request.content.title == "Send draft")
        #expect(request.content.subtitle.isEmpty)
        #expect(request.content.body.isEmpty)
        #expect(request.content.badge == nil)
        #expect(request.content.sound == nil)
        #expect(request.content.interruptionLevel == .timeSensitive)
        #expect(trigger.nextTriggerDate() == date)
        #expect(!trigger.repeats)

        let other = UNNotificationRequest(identifier: "other-notification", content: request.content, trigger: nil)
        let pending = [request, other]
        let identical = TaskNotificationRequests(notifications: original, pending: pending)
        #expect(identical.additions.isEmpty)
        #expect(identical.removals.isEmpty)

        let renamed = TaskNotificationRequests(notifications: notifications(title: "Send final draft", date: date), pending: pending)
        #expect(renamed.additions.map(\.identifier) == [request.identifier])
        #expect(renamed.additions.map(\.content.title) == ["Send final draft"])
        #expect(renamed.removals.isEmpty)

        let rescheduled = TaskNotificationRequests(notifications: notifications(title: "Send draft", date: later), pending: pending)
        #expect(rescheduled.additions.count == 1)
        #expect(rescheduled.additions.first?.identifier != request.identifier)
        #expect(rescheduled.removals == [request.identifier])

        let removed = TaskNotificationRequests(notifications: [], pending: pending)
        #expect(removed.additions.isEmpty)
        #expect(removed.removals == [request.identifier])
    }

    @Test func reconcilesSeparateUntimedTaskAlertsAtTheSharedTime() throws {
        guard #available(iOS 15, macOS 12, *) else { return }
        let calendar = Calendar.autoupdatingCurrent
        let now = Date()
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        let date = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow))
        let timedTask = TaskRecord(id: UUID(), attributes: ["status": "pending", "due": String(Int(date.timeIntervalSince1970))])
        let untimedTasks = ["Send draft", "Read notes"].map { title in
            var draft = TaskDraft(attributes: ["status": "pending", "description": title])
            draft.setScheduled(.init(date: tomorrow, hasTime: false))
            return TaskRecord(id: UUID(), attributes: draft.attributes)
        }

        func plan(minute: Int) -> TaskNotificationPlan {
            TaskNotificationPlan(tasks: [timedTask] + untimedTasks, at: now, calendar: calendar,
                                 untimedTaskTime: DateComponents(hour: 9, minute: minute))
        }

        let original = plan(minute: 0)
        let alerts = original.taskAlerts
        let initial = TaskNotificationRequests(notifications: alerts, untimedTaskAlerts: original.untimedTaskAlerts, pending: [])
        #expect(initial.additions.count == 3)
        let untimed = initial.additions.filter { $0.content.interruptionLevel == .active }
        #expect(Set(untimed.map(\.content.title)) == ["Send draft", "Read notes"])
        #expect(Set(untimed.map(\.identifier)).count == 2)
        for request in untimed {
            let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
            #expect(TaskNotificationRequests.owns(request.identifier))
            #expect(request.content.body.isEmpty)
            #expect(trigger.nextTriggerDate() == date)
            #expect(!trigger.repeats)
        }

        let pending = initial.additions
        let unchanged = TaskNotificationRequests(notifications: alerts, untimedTaskAlerts: original.untimedTaskAlerts, pending: pending)
        #expect(unchanged.additions.isEmpty)
        #expect(unchanged.removals.isEmpty)

        let later = plan(minute: 15).untimedTaskAlerts
        let edited = TaskNotificationRequests(notifications: alerts, untimedTaskAlerts: later, pending: pending)
        #expect(Set(edited.additions.map(\.identifier)) == Set(untimed.map(\.identifier)))
        #expect(edited.additions.allSatisfy { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() == date.addingTimeInterval(900) })
        #expect(edited.removals.isEmpty)

        let delivered = try #require(untimed.first)
        let updated = TaskNotificationRequests(notifications: alerts, untimedTaskAlerts: later, pending: pending,
                                               deliveredUntimedTaskIDs: [delivered.identifier])
        #expect(updated.additions.map(\.identifier) == untimed.dropFirst().map(\.identifier))
        #expect(updated.removals == [delivered.identifier])

        let obsolete = UNNotificationRequest(identifier: "tsk.today-summary.2030-03-09", content: delivered.content, trigger: nil)
        let disabled = TaskNotificationRequests(notifications: alerts, pending: pending + [obsolete])
        #expect(disabled.additions.isEmpty)
        #expect(Set(disabled.removals) == Set(untimed.map(\.identifier) + [obsolete.identifier]))

        let unrelated = (1...63).map {
            UNNotificationRequest(identifier: "other-\($0)", content: delivered.content, trigger: nil)
        }
        let full = TaskNotificationRequests(notifications: alerts, untimedTaskAlerts: original.untimedTaskAlerts, pending: unrelated)
        #expect(full.additions.count == 1)
        #expect(full.additions.first?.content.interruptionLevel == .timeSensitive)
        #expect(full.removals.isEmpty)
    }
}
#endif
