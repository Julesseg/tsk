import Foundation

public struct TaskViewSnapshot: Equatable, Sendable {
    public let tasks: [TaskRecord]
    public let allTasks: [TaskRecord]
    public let projects: [String]
    public let nextEvaluation: Date?
    public let ghostOccurrences: [TaskGhostOccurrence]

    public var listTasks: [TaskRecord] { tasks.filter { $0.recurrenceInspection?.kind != .template } }

    public init(tasks: [TaskRecord], allTasks: [TaskRecord], projects: [String], nextEvaluation: Date? = nil, ghostOccurrences: [TaskGhostOccurrence] = []) {
        self.tasks = tasks
        self.allTasks = allTasks
        self.projects = projects
        self.nextEvaluation = nextEvaluation
        self.ghostOccurrences = ghostOccurrences
    }
}

public extension TaskManager {
    func viewSnapshot(query: TaskQuery = .all, project: TaskProjectSelection = .all) async throws -> TaskViewSnapshot {
        let records = try await tasks()
        let instant = now()
        let visible = sortedTasks(records.filter { query.includes($0, now: instant, calendar: calendar) && project.includes($0) }, query: query, project: project, at: instant)
        return TaskViewSnapshot(tasks: visible, allTasks: records, projects: TaskProjectSelection.names(in: records))
    }

}
