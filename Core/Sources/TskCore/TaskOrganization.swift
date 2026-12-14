import Foundation

public enum TaskProjectSelection: Hashable, Sendable {
    case all
    case unassigned
    case project(String)

    public static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.all, .all), (.unassigned, .unassigned): true
        case (.project(let lhs), .project(let rhs)): UTF8String(lhs) == UTF8String(rhs)
        default: false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .all: hasher.combine(0)
        case .unassigned: hasher.combine(1)
        case .project(let name): hasher.combine(2); hasher.combine(UTF8String(name))
        }
    }

    public func includes(_ task: TaskRecord) -> Bool {
        switch self {
        case .all: true
        case .unassigned: task.project.isEmpty
        case .project(let name): UTF8String(task.project) == UTF8String(name)
        }
    }

    public static func names(in tasks: [TaskRecord]) -> [String] {
        Set(tasks.map(\.project).filter { !$0.isEmpty }.map { UTF8String($0) }).sorted().map(\.rawValue)
    }

    public var projectName: String? {
        if case .project(let name) = self { return name }
        return nil
    }

    public func replacingProjectPath(_ source: String, with destination: String?) -> Self {
        guard case .project(let path) = self, !source.isEmpty, path.utf8.starts(with: source.utf8) else { return self }
        let suffix = path.utf8.dropFirst(source.utf8.count)
        if suffix.isEmpty { return destination.map(Self.project) ?? .unassigned }
        guard let destination, suffix.first == UInt8(ascii: ".") else { return self }
        return .project(destination + String(decoding: suffix, as: UTF8.self))
    }
}

extension TaskRecord {
    public var project: String { attributes["project"] ?? "" }
    public var priority: String { attributes["priority"] ?? "" }
    public var tags: [String] { TaskOrganization.tags(in: attributes) }
}

extension TaskDraft {
    public var project: String {
        get { attributes["project"] ?? "" }
        set { attributes["project"] = newValue.isEmpty ? nil : newValue }
    }

    public var priority: String {
        get { attributes["priority"] ?? "" }
        set { attributes["priority"] = newValue.isEmpty ? nil : newValue }
    }

    public var tags: [String] { TaskOrganization.tags(in: attributes) }

    public mutating func addTag(_ tag: String) throws {
        try TaskOrganization.validateTag(tag)
        let key = "tag_\(tag)"
        if attributes[key] == nil { attributes[key] = "" }
    }

    public mutating func removeTag(_ tag: String) {
        attributes.removeValue(forKey: "tag_\(tag)")
    }
}

extension TaskManager {
    public func projects(query: TaskQuery = .all) async throws -> [String] {
        let records = try await tasks(query: query)
        return TaskProjectSelection.names(in: records)
    }

    public func renameProject(_ source: String, to destination: String) async throws {
        guard !source.isEmpty, !destination.isEmpty else { throw TaskManagementError.emptyProjectPath }
        guard !source.matchesBytes(destination) else { return }
        try await changeProjectAssignments(source, to: destination)
    }

    public func deleteProject(_ path: String) async throws {
        guard !path.isEmpty else { throw TaskManagementError.emptyProjectPath }
        try await changeProjectAssignments(path, to: nil)
    }

    private func changeProjectAssignments(_ source: String, to destination: String?) async throws {
        let lease = try await beginMutation()
        defer { endMutation(lease) }
        let timestamp = String(Int(now().timeIntervalSince1970))
        let snapshot = try await replica.tasks()
        let updates = snapshot.compactMap { task -> TaskAtomicUpdate? in
            let original = TaskProjectSelection.project(task.project)
            let replacement = original.replacingProjectPath(source, with: destination)
            guard replacement != original else { return nil }
            let project = replacement.projectName
            var patch: TaskAttributePatch = ["project": project, "modified": timestamp]
            if let project, let rank = TaskManualOrder.rank(task, attribute: TaskManualOrder.projectAttribute, group: task.project) {
                patch[TaskManualOrder.projectAttribute] = TaskManualOrder.value(group: project, rank: rank)
            }
            return TaskAtomicUpdate(id: task.id, expected: task.attributes, changes: patch)
        }
        guard !updates.isEmpty else { return }
        guard let atomic = replica as? any TaskAtomicSnapshotMutatingReplica else {
            throw TaskManagementError.storage("This storage adapter cannot update project assignments atomically.")
        }
        let saved = try await atomic.updateAtomically(updates, expecting: snapshot)
        await localChangeWasCommitted(tasks: saved)
    }
}

enum TaskOrganization {
    static func tags(in attributes: TaskAttributes) -> [String] {
        attributes.keys.compactMap { key in
            guard key.utf8.starts(with: "tag_".utf8), key.utf8.count > 4 else { return nil }
            return String(decoding: key.utf8.dropFirst(4), as: UTF8.self)
        }.sorted { UTF8String($0) < UTF8String($1) }
    }

    static func validateTag(_ tag: String) throws {
        let scalars = tag.unicodeScalars
        guard let first = scalars.first,
              !(48...57).contains(first.value),
              !"+-*/()<>^!%=~".unicodeScalars.contains(first),
              !scalars.contains(where: { $0.properties.isWhitespace }),
              !scalars.dropFirst().contains(":"),
              !scalars.allSatisfy({ (65...90).contains($0.value) }) else {
            throw TaskManagementError.invalidTag(tag)
        }
    }

    static func normalizedAttributes(_ attributes: TaskAttributes) throws -> TaskAttributes {
        let patch = try normalizedChanges(attributes.mapValues(Optional.some), original: [:])
        return patch.reduce(into: TaskAttributes()) { result, change in result[change.key] = change.value }
    }

    static func normalizedChanges(_ changes: TaskAttributePatch, original: TaskAttributes) throws -> TaskAttributePatch {
        var patch = changes
        if changes.keys.contains("project") {
            let project = changes["project"] ?? nil
            patch.updateValue(project?.isEmpty == false ? project : nil, forKey: "project")
        }
        if changes.keys.contains("priority") {
            let priority = changes["priority"] ?? nil
            guard priority == nil || priority == "" || ["H", "M", "L"].contains(priority ?? "") else {
                throw TaskManagementError.invalidPriority(priority ?? "")
            }
            patch.updateValue(priority?.isEmpty == false ? priority : nil, forKey: "priority")
        }
        let tagKeys = changes.keys.filter { $0.utf8.starts(with: "tag_".utf8) }
        for key in tagKeys where changes[key] != .some(nil) {
            try validateTag(String(decoding: key.utf8.dropFirst(4), as: UTF8.self))
        }
        if !tagKeys.isEmpty {
            var attributes = original
            for (key, value) in patch { attributes[key] = value }
            let tags = tags(in: attributes)
            patch.updateValue(tags.isEmpty ? nil : tags.joined(separator: ","), forKey: "tags")
        }
        return patch
    }
}

public enum TaskSelectionTagChange: Equatable, Sendable {
    case add(String)
    case remove(String)
}

extension TaskSelectionChanges {
    func organizationPatch(for task: TaskRecord) throws -> TaskAttributePatch {
        var patch: TaskAttributePatch = [:]
        for (key, choice) in [("project", project), ("priority", priority)] {
            guard let choice else { continue }
            let value = choice.isEmpty ? nil : choice
            if !value.matchesBytes(task.attributes[key]) { patch.updateValue(value, forKey: key) }
        }
        switch tag {
        case .add(let name):
            try TaskOrganization.validateTag(name)
            let key = "tag_" + name
            if task.attributes[key] == nil { patch[key] = "" }
        case .remove(let name):
            guard !name.isEmpty else { throw TaskManagementError.invalidTag(name) }
            let key = "tag_" + name
            if task.attributes[key] != nil { patch.updateValue(nil, forKey: key) }
        case nil: break
        }
        return try TaskOrganization.normalizedChanges(patch, original: task.attributes)
    }
}
