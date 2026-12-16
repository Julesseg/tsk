import Foundation

public enum ProjectArchive {
    fileprivate static let prefix = "archive."

    public static func archivedPath(_ path: String) -> String? {
        guard !path.isEmpty, path != "archive", restoredPath(path) == nil else { return nil }
        return prefix + path
    }

    public static func restoredPath(_ path: String) -> String? {
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        return String(decoding: path.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
    }
}

public struct ProjectTree: Sendable {
    public let active: [ProjectTreeRow]
    public let archived: [ProjectTreeRow]
    public var isEmpty: Bool { active.isEmpty && archived.isEmpty }

    public init(_ projects: [String]) {
        var activePaths: [String] = []
        var archivedPaths: [String] = []
        for project in projects where !project.isEmpty {
            if let path = ProjectArchive.restoredPath(project) {
                archivedPaths.append(path)
            } else {
                activePaths.append(project)
            }
        }
        active = ProjectTreeRow.rows(activePaths, prefix: "")
        archived = ProjectTreeRow.rows(archivedPaths, prefix: ProjectArchive.prefix)
    }
}

public struct ProjectTreeRow: Identifiable, Sendable {
    public let path: UTF8String
    public let name: String
    public let depth: Int
    public let isProject: Bool
    public var id: UTF8String { path }

    fileprivate static func rows(_ projects: [String], prefix: String) -> [Self] {
        let paths = projects
            .map { $0.components(separatedBy: ".").map { UTF8String($0) } }
            .sorted { $0.lexicographicallyPrecedes($1) }
        var rows: [Self] = []
        var seen = Set<UTF8String>()
        for components in paths {
            var pathName = prefix
            for (depth, component) in components.enumerated() {
                if depth > 0 { pathName += "." }
                pathName += component.rawValue
                let path = UTF8String(pathName)
                if seen.insert(path).inserted {
                    rows.append(Self(path: path, name: component.rawValue, depth: depth, isProject: depth == components.count - 1))
                }
            }
        }
        return rows
    }
}
