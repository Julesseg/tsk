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
        }.sorted(by: precedes)
    }

    fileprivate static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
        (lhs.fireDate, lhs.taskID.uuidString) < (rhs.fireDate, rhs.taskID.uuidString)
    }
}

public struct TaskNotificationPlan: Sendable {
    public let completedTaskIDs: Set<UUID>
    public let taskAlerts: [TaskNotification]
    public let untimedTaskAlerts: [TaskNotification]

    public init(tasks: [TaskRecord], at now: Date, calendar: Calendar = .autoupdatingCurrent,
                untimedTaskTime: DateComponents?) {
        completedTaskIDs = Set(tasks.lazy.filter { $0.status == "completed" }.map(\.id))
        taskAlerts = TaskNotification.upcoming(for: tasks, at: now, calendar: calendar)
        guard let hour = untimedTaskTime?.hour, (0..<24).contains(hour),
              let minute = untimedTaskTime?.minute, (0..<60).contains(minute) else {
            untimedTaskAlerts = []
            return
        }

        untimedTaskAlerts = tasks.compactMap { task in
            guard task.canComplete, !task.hasRolledOverSchedule,
                  let scheduled = task.scheduled(calendar: calendar), !scheduled.hasTime,
                  let fireDate = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: scheduled.date),
                  calendar.isDate(fireDate, inSameDayAs: scheduled.date), fireDate > now else { return nil }
            if let deadline = task.dateIntent(for: .deadline, calendar: calendar),
               deadline.hasTime, deadline.date == fireDate { return nil }
            return TaskNotification(taskID: task.id, title: task.description, fireDate: fireDate)
        }.sorted(by: TaskNotification.precedes)
    }
}

public extension TaskManager {
    func notificationPlan(untimedTaskTime: DateComponents?) async throws -> TaskNotificationPlan {
        let records = try await replica.tasks()
        return TaskNotificationPlan(tasks: records, at: now(), calendar: calendar, untimedTaskTime: untimedTaskTime)
    }
}
