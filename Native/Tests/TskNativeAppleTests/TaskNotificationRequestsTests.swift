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

    @Test func reconcilesOneSummaryPerDayAlongsideTimedTaskAlerts() throws {
        guard #available(iOS 15, macOS 12, *) else { return }
        let calendar = Calendar.autoupdatingCurrent
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: Date()))
        let date = try #require(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow))
        let later = date.addingTimeInterval(900)
        let task = TaskRecord(id: UUID(), attributes: ["status": "pending", "due": String(Int(date.timeIntervalSince1970))])
        let alerts = TaskNotification.upcoming(for: [task], at: Date())

        let initial = TaskNotificationRequests(notifications: alerts, todaySummaries: [date], pending: [])
        #expect(initial.additions.count == 2)
        let summary = try #require(initial.additions.first { $0.content.title == "Today" })
        let trigger = try #require(summary.trigger as? UNCalendarNotificationTrigger)
        #expect(TaskNotificationRequests.owns(summary.identifier))
        #expect(summary.content.body == "You have unfinished tasks in Today.")
        #expect(summary.content.interruptionLevel == .active)
        #expect(trigger.nextTriggerDate() == date)
        #expect(!trigger.repeats)

        let pending = initial.additions
        let unchanged = TaskNotificationRequests(notifications: alerts, todaySummaries: [date], pending: pending)
        #expect(unchanged.additions.isEmpty)
        #expect(unchanged.removals.isEmpty)
        let edited = TaskNotificationRequests(notifications: alerts, todaySummaries: [later], pending: pending)
        #expect(edited.additions.map(\.identifier) == [summary.identifier])
        #expect((edited.additions.first?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() == later)
        #expect(edited.removals.isEmpty)
        let alreadyDelivered = TaskNotificationRequests(notifications: alerts, todaySummaries: [later],
                                                       pending: pending, deliveredSummaryIDs: [summary.identifier])
        #expect(alreadyDelivered.additions.isEmpty)
        #expect(alreadyDelivered.removals == [summary.identifier])

        let disabled = TaskNotificationRequests(notifications: alerts, pending: pending)
        #expect(disabled.additions.isEmpty)
        #expect(disabled.removals == [summary.identifier])

        let unrelated = (1...63).map {
            UNNotificationRequest(identifier: "other-\($0)", content: summary.content, trigger: nil)
        }
        let full = TaskNotificationRequests(notifications: alerts, todaySummaries: [date], pending: unrelated)
        #expect(full.additions.count == 1)
        #expect(full.additions.first?.content.interruptionLevel == .timeSensitive)
        #expect(full.removals.isEmpty)
    }
}
#endif
