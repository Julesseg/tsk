#if canImport(UserNotifications)
import Foundation
import Testing
import TskCore
@testable import TskNative
import UserNotifications

struct TaskNotificationRequestsTests {
    @Test func completionDismissesDeliveredAlertsOnlyForTheCompletedTask() throws {
        guard #available(iOS 15, macOS 12, *) else { return }
        let now = Date()
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: now))
        var draft = TaskDraft(attributes: ["status": "pending", "description": "Send draft"])
        draft.setScheduled(.init(date: tomorrow, hasTime: false))
        let deadline = try #require(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: tomorrow))
        draft.setDateIntent(.init(date: deadline, hasTime: true), for: .deadline)
        let task = TaskRecord(id: UUID(), attributes: draft.attributes)
        let other = TaskRecord(id: UUID(), attributes: draft.attributes)
        let plan = TaskNotificationPlan(tasks: [task, other], at: now, untimedTaskTime: DateComponents(hour: 9, minute: 0))
        let requests = TaskNotificationRequests(plan: plan, pending: [])
        let delivered = requests.additions.map(\.identifier)
        let expected = delivered.filter { $0.contains(task.id.uuidString.lowercased()) }
        #expect(delivered.count == 4)
        #expect(expected.count == 2)

        draft.attributes["status"] = "completed"
        let completed = TaskRecord(id: task.id, attributes: draft.attributes)
        let later = TaskNotificationPlan(tasks: [completed, other], at: tomorrow.addingTimeInterval(86_400), untimedTaskTime: nil)
        let changes = TaskNotificationRequests(plan: later, pending: [], deliveredIDs: Set(delivered + ["other.\(task.id).alert"]))
        #expect(Set(changes.deliveredRemovals) == Set(expected))
    }

    @Test func registersTitleOnlyTimeSensitiveRequestsAndReconcilesChanges() throws {
        guard #available(iOS 15, macOS 12, *) else { return }
        let date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.up) + 3_600)
        let later = date.addingTimeInterval(60)
        let id = UUID()
        func plan(title: String, date: Date) -> TaskNotificationPlan {
            let task = TaskRecord(id: id, attributes: [
                "description": title, "status": "pending", "due": String(Int(date.timeIntervalSince1970)),
            ])
            return TaskNotificationPlan(tasks: [task], at: date.addingTimeInterval(-3_600), untimedTaskTime: nil)
        }

        let original = plan(title: "Send draft", date: date)
        let initial = TaskNotificationRequests(plan: original, pending: [])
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
        let identical = TaskNotificationRequests(plan: original, pending: pending)
        #expect(identical.additions.isEmpty)
        #expect(identical.removals.isEmpty)

        let renamed = TaskNotificationRequests(plan: plan(title: "Send final draft", date: date), pending: pending)
        #expect(renamed.additions.map(\.identifier) == [request.identifier])
        #expect(renamed.additions.map(\.content.title) == ["Send final draft"])
        #expect(renamed.removals.isEmpty)

        let rescheduled = TaskNotificationRequests(plan: plan(title: "Send draft", date: later), pending: pending)
        #expect(rescheduled.additions.count == 1)
        #expect(rescheduled.additions.first?.identifier != request.identifier)
        #expect(rescheduled.removals == [request.identifier])

        let empty = TaskNotificationPlan(tasks: [], at: date, untimedTaskTime: nil)
        let removed = TaskNotificationRequests(plan: empty, pending: pending)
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
        let initial = TaskNotificationRequests(plan: original, pending: [])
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
        let unchanged = TaskNotificationRequests(plan: original, pending: pending)
        #expect(unchanged.additions.isEmpty)
        #expect(unchanged.removals.isEmpty)

        let later = plan(minute: 15)
        let edited = TaskNotificationRequests(plan: later, pending: pending)
        #expect(Set(edited.additions.map(\.identifier)) == Set(untimed.map(\.identifier)))
        #expect(edited.additions.allSatisfy { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() == date.addingTimeInterval(900) })
        #expect(edited.removals.isEmpty)

        let delivered = try #require(untimed.first)
        let updated = TaskNotificationRequests(plan: later, pending: pending, deliveredIDs: [delivered.identifier])
        #expect(updated.additions.map(\.identifier) == untimed.dropFirst().map(\.identifier))
        #expect(updated.removals == [delivered.identifier])

        let obsolete = UNNotificationRequest(identifier: "tsk.today-summary.2030-03-09", content: delivered.content, trigger: nil)
        let timedOnly = TaskNotificationPlan(tasks: [timedTask], at: now, untimedTaskTime: nil)
        let disabled = TaskNotificationRequests(plan: timedOnly, pending: pending + [obsolete])
        #expect(disabled.additions.isEmpty)
        #expect(Set(disabled.removals) == Set(untimed.map(\.identifier) + [obsolete.identifier]))

        let unrelated = (1...63).map {
            UNNotificationRequest(identifier: "other-\($0)", content: delivered.content, trigger: nil)
        }
        let full = TaskNotificationRequests(plan: original, pending: unrelated)
        #expect(full.additions.count == 1)
        #expect(full.additions.first?.content.interruptionLevel == .timeSensitive)
        #expect(full.removals.isEmpty)
    }
}
#endif
