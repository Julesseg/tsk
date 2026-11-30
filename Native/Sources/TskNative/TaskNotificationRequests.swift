#if canImport(UserNotifications)
import Foundation
import TskCore
import UserNotifications

@available(iOS 15, macOS 12, *)
struct TaskNotificationRequests {
    private static let taskPrefix = "tsk.timed-task."
    private static let summaryPrefix = "tsk.today-summary."
    private static let maximumPendingRequests = 64

    let removals: [String]
    let additions: [UNNotificationRequest]

    init(notifications: [TaskNotification], todaySummaries: [Date] = [], pending: [UNNotificationRequest],
         deliveredSummaryIDs: Set<String> = []) {
        let owned = pending.filter { Self.owns($0.identifier) }
        var desired = notifications.map(Self.taskRequest)
        let summaryCapacity = max(0, Self.maximumPendingRequests - desired.count - (pending.count - owned.count))
        let summaries = todaySummaries.lazy.map(Self.summaryRequest)
            .filter { !deliveredSummaryIDs.contains($0.identifier) }
        desired.append(contentsOf: summaries.prefix(summaryCapacity))
        let identifiers = Set(desired.map(\.identifier))
        let existing = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0) })
        removals = owned.map(\.identifier).filter { !identifiers.contains($0) }
        additions = desired.filter { request in
            guard let prior = existing[request.identifier] else { return true }
            return !Self.matches(prior, request)
        }
    }

    static func owns(_ identifier: String) -> Bool {
        identifier.hasPrefix(taskPrefix) || identifier.hasPrefix(summaryPrefix)
    }

    private static func taskRequest(for notification: TaskNotification) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.interruptionLevel = .timeSensitive
        let identifier = taskPrefix + notification.taskID.uuidString.lowercased() + "." + String(notification.fireDate.timeIntervalSince1970)
        return request(identifier: identifier, content: content, fireDate: notification.fireDate)
    }

    private static func summaryRequest(for fireDate: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Today"
        content.body = "You have unfinished tasks in Today."
        let day = fireDate.formatted(Date.ISO8601FormatStyle(dateSeparator: .dash, timeZone: .current).year().month().day())
        return request(identifier: summaryPrefix + day, content: content, fireDate: fireDate)
    }

    private static func request(identifier: String, content: UNNotificationContent, fireDate: Date) -> UNNotificationRequest {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    private static func matches(_ prior: UNNotificationRequest, _ desired: UNNotificationRequest) -> Bool {
        guard let trigger = prior.trigger as? UNCalendarNotificationTrigger,
              !trigger.repeats, trigger.dateComponents == (desired.trigger as? UNCalendarNotificationTrigger)?.dateComponents else { return false }
        let content = prior.content
        return content.title.utf8.elementsEqual(desired.content.title.utf8)
            && content.body.utf8.elementsEqual(desired.content.body.utf8)
            && content.subtitle.isEmpty && content.sound == nil && content.badge == nil
            && content.interruptionLevel == desired.content.interruptionLevel
    }
}
#endif
