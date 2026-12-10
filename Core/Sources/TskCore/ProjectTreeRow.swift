import Foundation

public struct ProjectTreeRow: Identifiable, Sendable {
    public let path: UTF8String
    public let name: String
    public let depth: Int
    public let isProject: Bool
    public var id: UTF8String { path }

    public static func activeProjects(_ projects: [String]) -> [Self] {
        let paths = projects.filter { !$0.isEmpty && !$0.hasPrefix("archive.") }
            .map { $0.components(separatedBy: ".").map { UTF8String($0) } }
            .sorted { $0.lexicographicallyPrecedes($1) }
        var rows: [Self] = []
        var seen = Set<UTF8String>()
        for components in paths {
            var prefix = ""
            for (depth, component) in components.enumerated() {
                if depth > 0 { prefix += "." }
                prefix += component.rawValue
                let path = UTF8String(prefix)
                if seen.insert(path).inserted {
                    rows.append(Self(path: path, name: component.rawValue, depth: depth, isProject: depth == components.count - 1))
                }
            }
        }
        return rows
    }
}
