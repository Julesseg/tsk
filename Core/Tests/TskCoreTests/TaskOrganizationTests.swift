import Foundation
import Testing
@testable import TskCore

@Test func organizationMovesTaskBetweenExactProjectViewsAndPreservesOtherAttributes() async throws {
    let manager = TaskManager(replica: TestReplica())
    var draft = TaskDraft(description: "Organize work", attributes: ["opaque": "retain"])
    draft.project = "Home"
    draft.priority = "H"
    try draft.addTag("errands")
    let original = try await manager.create(draft)
    #expect(original.tags == ["errands"])
    #expect(try await manager.tasks(query: .unfinished, project: .project("Home")) == [original])
    let revised = try await manager.update(id: original.id, changes: ["project": "Home.Office", "priority": "M", "tag_errands": nil, "tag_next": ""])
    #expect(try await manager.tasks(query: .unfinished, project: .project("Home")).isEmpty)
    #expect(try await manager.tasks(query: .unfinished, project: .project("Home.Office")) == [revised])
    #expect(try await manager.projects() == ["Home.Office"])
    #expect(revised.id == original.id)
    #expect(revised.tags == ["next"])
    #expect(revised.attributes["opaque"] == "retain")
    #expect(revised.attributes["tags"] == "next")
}

@Test func invalidOrganizationChangesFailWithoutReplacingExistingFields() async throws {
    let manager = TaskManager(replica: TestReplica())
    let original = try await manager.create(TaskDraft(description: "Keep original", attributes: ["priority": "H", "opaque": "retain"]))
    await #expect(throws: TaskManagementError.invalidPriority("urgent")) {
        try await manager.update(id: original.id, changes: ["priority": "urgent", "project": "Changed"])
    }
    await #expect(throws: TaskManagementError.invalidTag("bad tag")) {
        try await manager.update(id: original.id, changes: ["tag_bad tag": ""])
    }
    #expect(try await manager.task(id: original.id) == original)
}

@Test func legacyTagStringAndUnrecognizedPriorityDoNotOverrideAuthoritativeTagsOrBlockUnrelatedEdits() async throws {
    let replica = TestReplica()
    let imported = try await replica.create(id: UUID(), attributes: ["description": "Imported", "status": "pending", "priority": "custom", "tag_home": "x", "tags": "ghost", "opaque": "retain"])
    let manager = TaskManager(replica: replica)
    let revised = try await manager.update(id: imported.id, changes: ["description": "Revised"])
    #expect(revised.tags == ["home"])
    #expect(revised.priority == "custom")
    #expect(revised.attributes["tags"] == "ghost")
    #expect(revised.attributes["opaque"] == "retain")
    #expect(try await manager.tasks(project: .unassigned) == [revised])
}

@Test func organizationCanBeClearedWithoutChangingOtherTaskFields() async throws {
    let manager = TaskManager(replica: TestReplica())
    let original = try await manager.create(TaskDraft(description: "Organized", attributes: ["project": "Home", "priority": "L", "tag_home": "x", "opaque": "retain"]))
    let cleared = try await manager.update(id: original.id, changes: ["project": "", "priority": "", "tag_home": nil])
    #expect(cleared.project.isEmpty)
    #expect(cleared.priority.isEmpty)
    #expect(cleared.tags.isEmpty)
    #expect(cleared.attributes["tags"] == nil)
    #expect(cleared.attributes["opaque"] == "retain")
    #expect(try await manager.tasks(project: .unassigned) == [cleared])
}

@Test func projectNamesRetainExactWhitespaceAsWellAsCase() async throws {
    let manager = TaskManager(replica: TestReplica())
    let spaced = try await manager.create(TaskDraft(description: "Exact name", attributes: ["project": " Home "]))
    #expect(spaced.project == " Home ")
    #expect(try await manager.tasks(project: .project("Home")).isEmpty)
    #expect(try await manager.tasks(project: .project(" Home ")) == [spaced])
}

@Test func inboxKeepsOnlyUnfinishedOrphansWhileProjectsKeepScheduledMembers() async throws {
    let now = Date(timeIntervalSince1970: 1792144800)
    let replica = TestReplica()
    let manager = TaskManager(replica: replica, now: { now })
    for (name, fields) in [
        ("Undated orphan", [String: String]()),
        ("Deadline orphan", ["due": "1792231200"]),
        ("Scheduled orphan", ["scheduled": "1792231200"]),
        ("Project backlog", ["project": "Work"]),
        ("Project scheduled", ["project": "Work", "scheduled": "1792231200"]),
        ("Completed orphan", ["status": "completed"])
    ] {
        _ = try await replica.create(id: UUID(), attributes: TaskAttributes(["description": name, "status": "pending"].merging(fields) { _, new in new }))
    }
    #expect(Set(try await manager.tasks(query: .inbox).map(\.description)) == ["Undated orphan", "Deadline orphan"])
    #expect(Set(try await manager.tasks(query: .unfinished, project: .project("Work")).map(\.description)) == ["Project backlog", "Project scheduled"])
    #expect(try await manager.dayPage(on: Date(timeIntervalSince1970: 1792231200)).contains { $0.description == "Deadline orphan" })
}

@Test func workspaceProjectTreeGroupsPathsAndKeepsHistoricalProjectsSelectable() async throws {
    let manager = TaskManager(replica: TestReplica())
    for name in ["app.tsk.ios", "app-other", "app.tsk", "archive.old", "archive.old.trip", "archive2", "app.tsk.history"] {
        let task = try await manager.create(TaskDraft(description: name, attributes: ["project": name]))
        if name == "app.tsk.history" { _ = try await manager.complete(id: task.id) }
    }
    let tree = ProjectTree(try await manager.projects())
    let rows = tree.active
    #expect(rows.map(\.path.rawValue) == ["app", "app.tsk", "app.tsk.history", "app.tsk.ios", "app-other", "archive2"])
    #expect(tree.archived.map(\.path.rawValue) == ["archive.old", "archive.old.trip"])
    #expect(tree.archived.map(\.name) == ["old", "trip"])
    #expect(tree.archived.map(\.depth) == [0, 1])
    #expect(rows.map(\.depth) == [0, 1, 2, 2, 0, 0])
    #expect(rows.map(\.isProject) == [false, true, true, true, true, true])
}

@Test func archivingAProjectKeepsScheduledWorkInThePlanner() async throws {
    let day = Date(timeIntervalSince1970: 1792144800)
    let project = "training.valencia_marathon"
    let task = TaskRecord(id: UUID(), attributes: ["project": project, "status": "pending", "description": "Run",
                                                 "scheduled": "1792144800", "due": "1792231200"])
    let manager = TaskManager(replica: OccurrenceReplica(records: [task]), now: { day })

    let archived = try #require(ProjectArchive.archivedPath(project))
    #expect(archived == "archive.training.valencia_marathon")
    try await manager.renameProject(project, to: archived)
    let run = try #require(try await manager.dayPage(on: day).first { $0.id == task.id })
    #expect(run.project == archived)
    #expect(run.status == "pending")
    #expect(run.attributes["scheduled"] == "1792144800")
    #expect(run.attributes["due"] == "1792231200")
    #expect(ProjectArchive.restoredPath(archived) == project)
}

@Test func archiveRootAndImportedPathsKeepTheirExactMeaning() {
    #expect(ProjectArchive.archivedPath("archive") == nil)
    #expect(ProjectArchive.restoredPath("archive.archive.old") == "archive.old")
    #expect(ProjectTree(["archive."]).archived.map(\.path.rawValue) == ["archive."])
    #expect(ProjectArchive.restoredPath("archive.") == "")
}

@Test func renamingAProjectMovesItsExactPathAndDescendantsWithoutChangingTaskState() async throws {
    let task = TaskRecord(id: UUID(), attributes: ["project": "app.tsk", "status": "pending", "description": "Parent"])
    let child = TaskRecord(id: UUID(), attributes: ["project": "app.tsk.ios.release", "status": "completed", "end": "100", "opaque": "keep"])
    let sibling = TaskRecord(id: UUID(), attributes: ["project": "app.tsktools", "status": "pending"])
    let outside = TaskRecord(id: UUID(), attributes: ["project": "App.tsk.ios", "status": "completed"])
    let replica = OccurrenceReplica(records: [task, child, sibling, outside])
    let manager = TaskManager(replica: replica, now: { Date(timeIntervalSince1970: 200) })

    try await manager.renameProject("app.tsk", to: "work.tasks")

    #expect(try await manager.projects() == ["App.tsk.ios", "app.tsktools", "work.tasks", "work.tasks.ios.release"])
    #expect(try await manager.task(id: task.id).project == "work.tasks")
    let moved = try await manager.task(id: child.id)
    #expect(moved.attributes == ["project": "work.tasks.ios.release", "status": "completed", "end": "100", "opaque": "keep", "modified": "200"])
    #expect(try await manager.task(id: sibling.id) == sibling)
    #expect(try await manager.task(id: outside.id) == outside)
}

@Test func deletingAProjectPreservesItsTasksAndTurnsItsPathIntoAGrouping() async throws {
    let task = TaskRecord(id: UUID(), attributes: ["project": "work.tasks", "status": "pending", "description": "Parent"])
    let history = TaskRecord(id: UUID(), attributes: ["project": "work.tasks", "status": "completed", "end": "100"])
    let child = TaskRecord(id: UUID(), attributes: ["project": "work.tasks.ios", "status": "pending"])
    let replica = OccurrenceReplica(records: [task, history, child])
    let manager = TaskManager(replica: replica, now: { Date(timeIntervalSince1970: 200) })

    try await manager.deleteProject("work.tasks")

    #expect(try await manager.task(id: task.id).attributes == ["status": "pending", "description": "Parent", "modified": "200"])
    #expect(try await manager.task(id: history.id).attributes == ["status": "completed", "end": "100", "modified": "200"])
    #expect(try await manager.task(id: child.id) == child)
    let tree = ProjectTree(try await manager.projects()).active
    #expect(tree.map(\.path.rawValue) == ["work", "work.tasks", "work.tasks.ios"])
    #expect(tree.map(\.isProject) == [false, false, true])
}

@Test func projectRenameRejectsAStaleBranchWhenSyncAddsAMemberBeforeSave() async throws {
    let task = TaskRecord(id: UUID(), attributes: ["project": "app.tsk", "status": "pending"])
    let incoming = TaskRecord(id: UUID(), attributes: ["project": "app.tsk.ios", "status": "completed"])
    let replica = OccurrenceReplica(records: [task])
    let manager = TaskManager(replica: replica)
    await replica.receiveAfterNextRead(incoming)

    await #expect(throws: (any Error).self) { try await manager.renameProject("app.tsk", to: "work.tasks") }
    #expect(try await manager.task(id: task.id) == task)
    #expect(try await manager.task(id: incoming.id) == incoming)

    try await manager.renameProject("app.tsk", to: "work.tasks")
    #expect(try await manager.projects() == ["work.tasks", "work.tasks.ios"])
}
