public enum WorkspaceView: Equatable, Sendable {
    case today, inbox, projects, project(UTF8String?)

    public var title: String {
        switch self {
        case .today: "Today"
        case .inbox: "Inbox"
        case .projects: "Projects"
        case .project(let path): path?.rawValue ?? "No project"
        }
    }

    public var query: TaskQuery {
        switch self {
        case .today: .today
        case .inbox: .inbox
        case .projects, .project: .unfinished
        }
    }
}
