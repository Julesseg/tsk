import Foundation

public struct TaskNotification: Sendable {
    public let taskID: UUID
    public let title: String
    public let fireDate: Date

    public static func upcoming(for tasks: [TaskRecord], at now: Date, calendar: Calendar = .autoupdatingCurrent) -> [Self] {
        tasks.filter(\.canComplete).flatMap { task in
            let dates = TaskDateField.allCases.compactMap { field -> Date? in
                guard let intent = task.dateIntent(for: field, calendar: calendar),
                      intent.hasTime, intent.date > now else { return nil }
                return intent.date
            }
            return Set(dates).map { Self(taskID: task.id, title: task.description, fireDate: $0) }
        }.sorted { ($0.fireDate, $0.taskID.uuidString) < ($1.fireDate, $1.taskID.uuidString) }
    }
}

public struct TaskNotificationPlan: Sendable {
    public let taskAlerts: [TaskNotification]
    public let todaySummaries: [Date]

    public init(tasks: [TaskRecord], at now: Date, calendar: Calendar = .autoupdatingCurrent,
                todaySummaryTime: DateComponents?) {
        taskAlerts = TaskNotification.upcoming(for: tasks, at: now, calendar: calendar)
        guard let hour = todaySummaryTime?.hour, (0..<24).contains(hour),
              let minute = todaySummaryTime?.minute, (0..<60).contains(minute) else {
            todaySummaries = []
            return
        }

        let today = calendar.startOfDay(for: now)
        let unfinished = tasks.filter { TaskQuery.unfinished.includes($0, now: now, calendar: calendar) }
        todaySummaries = (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fireDate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  calendar.isDate(fireDate, inSameDayAs: day), fireDate > now,
                  unfinished.contains(where: { $0.isInToday(at: day, calendar: calendar) }) else { return nil }
            return fireDate
        }
    }
}

public extension TaskManager {
    func notificationPlan(todaySummaryTime: DateComponents?) async throws -> TaskNotificationPlan {
        let records = try await replica.tasks()
        return TaskNotificationPlan(tasks: records, at: now(), calendar: calendar, todaySummaryTime: todaySummaryTime)
    }
}
