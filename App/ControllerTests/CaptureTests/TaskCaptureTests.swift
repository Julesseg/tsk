import Foundation
import Testing
import TskCore

private actor CaptureReplica: TaskReplica {
    var records: [TaskRecord] = []
    var failWrites = false
    var beforeNextCreate: (@Sendable () async -> Void)?
    func setFailure(_ failure: Bool) { failWrites = failure }
    func beforeCreate(_ action: @escaping @Sendable () async -> Void) { beforeNextCreate = action }
    private var beforeNextRead: (@Sendable () async -> Void)?
    func beforeRead(_ action: @escaping @Sendable () async -> Void) { beforeNextRead = action }
    func tasks() async throws -> [TaskRecord] {
        let action = beforeNextRead
        beforeNextRead = nil
        await action?()
        return records
    }
    func create(id: UUID, attributes: TaskAttributes) async throws -> TaskRecord {
        let beforeCreate = beforeNextCreate
        beforeNextCreate = nil
        await beforeCreate?()
        if failWrites { throw TaskManagementError.storage("Capture storage unavailable") }
        let task = TaskRecord(id: id, attributes: attributes)
        records.append(task)
        return task
    }
    func update(id: UUID, changes: TaskAttributePatch) async throws -> TaskRecord {
        if failWrites { throw TaskManagementError.storage("Capture storage unavailable") }
        let index = records.firstIndex { $0.id == id }!
        for (key, value) in changes { records[index].attributes[key] = value }
        return records[index]
    }
}

@MainActor @Test func repeatedCaptureRetainsOneDraftAndBlankCollapseCreatesNothing() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    await store.beginCapture(reduceMotion: true)
    let editing = try #require(store.rowEditing)
    await editing.setExpanded(true, reduceMotion: true)
    await store.beginCapture(reduceMotion: true)
    #expect(store.rowEditing === editing)
    #expect(await editing.saveAndCollapse(in: store, reduceMotion: true))
    #expect(store.rowEditing == nil)
    #expect(try await manager.tasks().isEmpty)
}

@MainActor @Test func failedCaptureKeepsInputAndRetryCreatesExactlyOneTask() async throws {
    let replica = CaptureReplica()
    let manager = TaskManager(replica: replica)
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.query = .completed
    await store.beginCapture(reduceMotion: true)
    let editing = try #require(store.rowEditing)
    await editing.setExpanded(true, reduceMotion: true)
    editing.draft.taskDraft.description = "Keep until saved"
    let draftID = editing.draft.original.id
    await replica.setFailure(true)
    #expect(!(await editing.submitCapture(draftID, in: store, reduceMotion: true)))
    #expect(store.rowEditing === editing)
    #expect(editing.isExpanded)
    #expect(editing.draft.original.id == draftID)
    #expect(editing.error?.contains("Capture storage unavailable") == true)
    #expect(editing.draft.taskDraft.description == "Keep until saved")
    #expect(try await manager.tasks().isEmpty)
    await replica.setFailure(false)
    #expect(await editing.submitCapture(draftID, in: store, reduceMotion: true))
    #expect(!(await editing.submitCapture(draftID, in: store, reduceMotion: true)))
    #expect(store.rowEditing?.error == nil)
    #expect(store.rowEditing?.draft.taskDraft.description == "")
    #expect(try await manager.tasks().map(\.description) == ["Keep until saved"])
    #expect(store.tasks.isEmpty)
    #expect(store.captureConfirmation?.description == "Keep until saved")
}

@MainActor @Test func successiveCaptureSubmissionsRestoreProjectDefaultsAndIgnoreStaleInput() async throws {
    let replica = CaptureReplica()
    let manager = TaskManager(replica: replica)
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.selectWorkspaceView(.projects)
    await store.reload()
    store.projectSelection = .project("Work")
    await store.beginCapture(reduceMotion: true)
    let editing = try #require(store.rowEditing)
    await editing.setExpanded(true, reduceMotion: true)
    let firstDraft = editing.draft.original.id
    editing.draft.taskDraft.description = "First task"
    editing.draft.taskDraft.attributes["priority"] = "H"
    editing.draft.noteInput = "Only on the first task"
    await replica.beforeCreate { @MainActor in editing.draft.taskDraft.description += "Second task" }
    #expect(await editing.submitCapture(firstDraft, in: store, reduceMotion: true))
    #expect(store.rowEditing?.isExpanded == true)
    #expect(store.rowEditing?.draft.original.id != firstDraft)
    #expect(store.rowEditing?.draft.taskDraft.description == "Second task")
    #expect(store.rowEditing?.draft.taskDraft.project == "Work")
    #expect(store.visibleTasks.map(\.description) == ["First task"])

    let next = try #require(store.rowEditing)
    #expect(!(await editing.submitCapture(firstDraft, in: store, reduceMotion: true)))
    #expect(store.rowEditing === next)
    #expect(await next.submitCapture(next.draft.original.id, in: store, reduceMotion: true))

    let blank = try #require(store.rowEditing)
    #expect(blank.draft.taskDraft.description == "")
    #expect(await blank.submitCapture(blank.draft.original.id, in: store, reduceMotion: true))
    #expect(store.rowEditing == nil)
    let tasks = try await manager.tasks()
    #expect(Set(tasks.map(\.description)) == ["First task", "Second task"])
    #expect(tasks.count == 2)
    let first = try #require(tasks.first { $0.description == "First task" })
    let second = try #require(tasks.first { $0.description == "Second task" })
    #expect(first.project == "Work" && second.project == "Work")
    #expect(first.attributes["priority"] == "H" && second.attributes["priority"] == nil)
    #expect(first.annotations.map(\.text) == ["Only on the first task"])
    #expect(second.annotations.isEmpty)
}

@MainActor @Test func revertingAnInvalidEditClosesWithoutRefreshingTheList() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let task = try await manager.create(TaskDraft(description: "Original"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    try await store.openNavigation(manager.navigationDestination(taskID: task.id))
    let editing = try #require(store.rowEditing)
    editing.draft.taskDraft.description = " "
    #expect(!(await editing.saveAndCollapse(in: store, reduceMotion: true)))
    #expect(editing.isExpanded)
    #expect(editing.error != nil)
    let generation = store.filterRefreshGeneration
    editing.draft.taskDraft.description = task.description
    #expect(await editing.saveAndCollapse(in: store, reduceMotion: true))
    #expect(store.rowEditing == nil)
    #expect(store.error == nil)
    #expect(store.filterRefreshGeneration == generation)
}

@MainActor @Test func captureFinishesExistingEditsBeforeFreezingTheNewList() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let original = try await manager.create(TaskDraft(description: "Original"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.selectWorkspaceView(.inbox)
    await store.reload()
    store.expandRow(original)
    let editing = try #require(store.rowEditing)
    await editing.setExpanded(true, reduceMotion: true)
    editing.draft.taskDraft.description = "Revised"
    await store.beginCapture(reduceMotion: true)
    #expect(store.rowEditing?.isCapture == true)
    #expect(store.visibleTasks.map(\.description) == ["Revised"])
    #expect(try await manager.tasks().map(\.description) == ["Revised"])
}

@MainActor @Test func captureCannotReplaceAnInvalidExistingEditorOrItsOpenPicker() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let original = try await manager.create(TaskDraft(description: "Original"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.selectWorkspaceView(.inbox)
    await store.reload()
    store.expandRow(original)
    let editing = try #require(store.rowEditing)
    await editing.setExpanded(true, reduceMotion: true)
    editing.draft.taskDraft.description = " "
    await store.beginCapture(reduceMotion: true)
    #expect(store.rowEditing === editing)
    #expect(editing.error != nil)
    editing.draft.taskDraft.description = "Revised"
    editing.parameter = .tags
    await store.beginCapture(reduceMotion: true)
    #expect(store.rowEditing === editing)
    #expect(editing.parameter == nil)
    #expect(try await manager.task(id: original.id).description == "Original")
}

@MainActor @Test func captureEndsSelectionBeforeFreezingTheDraftList() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let task = try await manager.create(TaskDraft(description: "Existing task"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.selectWorkspaceView(.inbox)
    await store.reload()
    store.selectedTaskIDs = [task.id]
    store.isSelectionGestureActive = true
    store.selectionGestureTasks = []
    await store.beginCapture(reduceMotion: true)
    #expect(store.rowEditing?.isCapture == true)
    #expect(!store.isSelectingTasks)
    #expect(!store.isSelectionGestureActive)
    #expect(store.visibleTasks.map(\.description) == ["Existing task"])
}

@MainActor @Test func taskURLPreparationRetainsInvalidCaptureAndSavesItsCorrectedFields() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    let openPanel = UUID()
    store.presentedTaskPanels.insert(openPanel)
    #expect(!(await store.prepareForTaskActionNavigation()))
    store.presentedTaskPanels.remove(openPanel)
    await store.beginCapture(reduceMotion: true)
    let editing = try #require(store.rowEditing)
    await editing.setExpanded(true, reduceMotion: true)
    #expect(!(await store.prepareForTaskActionNavigation()))
    #expect(store.rowEditing === editing)
    #expect(editing.error != nil)
    editing.draft.taskDraft.description = "Capture before URL"
    editing.parameter = .tags
    editing.draft.tagInput = "bad tag"
    #expect(!(await store.prepareForTaskActionNavigation()))
    #expect(store.rowEditing === editing)
    #expect(editing.parameter == .tags)
    #expect(editing.draft.tagInput == "bad tag")
    #expect(try await manager.tasks().isEmpty)
    editing.draft.tagInput = "trip"
    #expect(await store.prepareForTaskActionNavigation())
    #expect(store.rowEditing == nil)
    let saved = try #require(try await manager.tasks().first)
    #expect(saved.description == "Capture before URL")
    #expect(saved.tags == ["trip"])
}

@MainActor @Test func nestedLinkedTaskDraftAndPanelGateRemainVisibleToRootURLNavigation() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    let nested = store.linkedTaskStore(for: UUID()).linkedTaskStore(for: UUID())
    let panel = UUID()
    nested.presentedTaskPanels.insert(panel)
    #expect(await store.prepareForTaskActionNavigation() == false)
    var validated = false
    nested.taskActionDraftCommit = (panel, {
        validated = true
        return false
    })
    #expect(await store.prepareForTaskActionNavigation() == false)
    #expect(validated)
    nested.presentedTaskPanels.remove(panel)
    nested.taskActionDraftCommit = nil
    #expect(await store.prepareForTaskActionNavigation())
}

@MainActor @Test func navigationSavesValidDraftAndRestoresOriginalWorkspace() async throws {
    let replica = CaptureReplica()
    let manager = TaskManager(replica: replica)
    let original = try await manager.create(TaskDraft(description: "Original"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.selectWorkspaceView(.today)
    await store.beginCapture(reduceMotion: true)
    let editing = try #require(store.rowEditing)
    await editing.setExpanded(true, reduceMotion: true)
    editing.draft.taskDraft.description = "Saved before navigation"
    let controller = TaskURLController { _ in Issue.record("Unexpected callback"); return false }
    controller.navigate = store.openNavigation
    await controller.receive(try #require(URL(string: "tsk://open-task?id=" + original.id.uuidString)), store: store)
    #expect(store.rowEditing?.draft.original.id == original.id)
    #expect(store.rowEditing?.isExpanded == true)
    #expect(store.query == .unfinished)
    #expect(await store.returnFromNavigation())
    #expect(store.selectedWorkspaceView == .today)
    #expect(store.rowEditing == nil)
    #expect(try await manager.tasks().count == 2)
}

@MainActor @Test func completeURLProtectsDraftAndReportsUndeliverableCallbackAfterSaving() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let original = try await manager.create(TaskDraft(description: "Original"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    var callbacks: [URL] = []
    let controller = TaskURLController { url in
        callbacks.append(url)
        return url.host == "error"
    }
    controller.navigate = store.openNavigation
    store.selectWorkspaceView(.inbox)
    await store.reload()
    store.expandRow(original)
    let edit = try #require(store.rowEditing)
    await edit.setExpanded(true, reduceMotion: true)
    edit.draft.taskDraft.description = " "
    let request = try #require(URL(string: "tsk://complete?id=" + original.id.uuidString + "&x-success=caller%3A%2F%2Fdone&x-error=caller%3A%2F%2Ferror"))
    await controller.receive(request, store: store)
    #expect(store.rowEditing === edit)
    #expect(edit.error != nil)
    #expect(callbacks.map(\.host) == ["error"])
    #expect(try await manager.task(id: original.id).status == "pending")

    edit.draft.taskDraft.description = "Saved draft"
    await controller.receive(request, store: store)
    #expect(callbacks.map(\.host) == ["error", "done"])
    #expect(controller.message?.contains(original.id.uuidString) == true)
    #expect(controller.message?.contains("callback could not be delivered") == true)
    let saved = try await manager.task(id: original.id)
    #expect(saved.description == "Saved draft")
    #expect(saved.status == "completed")
}

@MainActor @Test func queuedFindShowsSavedMatchAndRemovesItAfterDeletion() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let task = try await manager.create(TaskDraft(description: "Train"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    let controller = TaskURLController { _ in Issue.record("Unexpected callback"); return false }
    await controller.receive(try #require(URL(string: "tsk://find?description=train")), store: nil)
    controller.navigate = store.openNavigation
    await controller.executePending(in: store)
    let results = try #require(controller.findResults)
    #expect(results.currentTasks(in: store).map(\.id) == [task.id])

    await controller.receive(try #require(URL(string: "tsk://delete?id=" + task.id.uuidString)), store: store)
    #expect(controller.deletedTaskID == task.id)
    #expect(controller.findResults?.id == results.id)
    #expect(results.currentTasks(in: store).isEmpty)
}

@MainActor @Test func navigationFailureRetainsDraftPickerAndNestedGateUntilSuccessfulSave() async throws {
    let replica = CaptureReplica()
    let manager = TaskManager(replica: replica)
    let original = try await manager.create(TaskDraft(description: "Original"))
    _ = try await manager.create(TaskDraft(description: "Another task"))
    let root = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    let nested = root.linkedTaskStore(for: original.id)
    await nested.reload()
    #expect(nested.tasks.map(\.id) == [original.id])
    nested.expandRow(original)
    let row = try #require(nested.rowEditing)
    await row.setExpanded(true, reduceMotion: true)
    row.draft.taskDraft.description = "Retained nested draft"
    row.parameter = .tags
    row.draft.tagInput = "two words"
    let panel = UUID()
    nested.presentedTaskPanels.insert(panel)
    nested.taskActionDraftCommit = (panel, { await nested.saveRowForTaskActionNavigation() })
    #expect(!(await root.prepareForTaskActionNavigation()))
    #expect(nested.rowEditing === row)
    #expect(row.parameter == .tags)
    #expect(row.error != nil)
    row.draft.tagInput = "valid"
    await replica.setFailure(true)
    #expect(!(await root.prepareForTaskActionNavigation()))
    #expect(nested.rowEditing === row)
    #expect(row.isExpanded)
    #expect(row.parameter == .tags)
    #expect(row.error?.contains("Capture storage unavailable") == true)
    #expect(root.navigationReturn == nil)
    await replica.setFailure(false)
    #expect(await root.prepareForTaskActionNavigation())
    #expect(nested.rowEditing == nil)
    #expect(try await manager.task(id: original.id).tags == ["valid"])
}

@MainActor @Test func completedOccurrenceExpandsReadOnlyAndClosesWithoutMutation() async throws {
    let replica = CaptureReplica()
    let id = UUID()
    _ = try await replica.create(id: id, attributes: ["description": "Completed occurrence", "status": "completed", "parent": UUID().uuidString, "imask": "0", "due": "2000000000"])
    let manager = TaskManager(replica: replica)
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    try await store.openNavigation(manager.navigationDestination(taskID: id))
    let row = try #require(store.rowEditing)
    #expect(row.draft.original.canEdit == false)
    #expect(row.isExpanded)
    #expect(await store.returnFromNavigation())
    #expect(try await manager.task(id: id).description == "Completed occurrence")
    #expect(store.rowEditing == nil)
}

@MainActor @Test func workspaceCaptureDefaultsStaySeparateFromExternalActions() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    let day = try #require(Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())))
    for (view, project, scheduled) in [(WorkspaceView.today, "", Optional(day)), (.projects, "Work", nil), (.inbox, "", nil)] {
        store.selectWorkspaceView(view)
        await store.reload()
        if view == .today { store.plannerDay = day }
        if view == .projects { store.projectSelection = .project("Work") }
        #expect(store.selectedWorkspaceView == view)
        await store.beginCapture(reduceMotion: true)
        let editing = try #require(store.rowEditing)
        await editing.setExpanded(true, reduceMotion: true)
        #expect(editing.draft.taskDraft.plannedDate == scheduled)
        #expect(editing.draft.taskDraft.project == project)
        #expect(editing.draft.taskDraft.scheduled()?.hasTime != true)
        #expect(await editing.saveAndCollapse(in: store, reduceMotion: true))
        let external = try await manager.addTask(AddTaskInput(description: "External from " + view.title))
        #expect(external.plannedDate == nil && external.project.isEmpty)
        let supplied = try await manager.addTask(AddTaskInput(description: "Explicit from " + view.title, project: "Home", scheduled: day))
        #expect(supplied.plannedDate == day && supplied.project == "Home")
    }
}

@MainActor @Test func calendarSelectionBlocksDaySwipesAndRetainsSelectionWhenSchedulingFails() async throws {
    let manager = TaskManager(replica: CaptureReplica())
    let task = try await manager.create(TaskDraft(description: "Keep selected"))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.selectWorkspaceView(.today)
    await store.reload()
    let original = store.displayedDay
    let next = Calendar.current.date(byAdding: .day, value: 1, to: original)!
    store.browseDay(next)
    await store.reload()
    #expect(store.displayedDay == next)
    store.selectedTaskIDs = [task.id]
    store.moveDay(by: -1)
    #expect(store.displayedDay == next)
    var calendarExpanded = true
    await store.scheduleSelection(on: original) { calendarExpanded = false }
    #expect(calendarExpanded)
    #expect(store.selectedTaskIDs == [task.id])
    #expect(store.isSelectingTasks)
    #expect(store.error != nil)
    #expect(try await manager.task(id: task.id).plannedDate == nil)
    store.endTaskSelection()
    #expect(!store.isSelectingTasks)
}

@MainActor @Test func nativeDraggingAdmitsOnlySelectedMembersAndKeepsSelectionNavigationLocked() async throws {
    let day = Calendar.autoupdatingCurrent.startOfDay(for: Date())
    let first = TaskRecord(id: UUID(), attributes: ["status": "pending", "description": "First", "scheduled": String(Int(day.timeIntervalSince1970))])
    let external = TaskRecord(id: UUID(), attributes: ["status": "pending", "description": "External", "scheduled": String(Int(day.timeIntervalSince1970) + 3600)])
    let second = TaskRecord(id: UUID(), attributes: ["status": "pending", "description": "Second", "scheduled": String(Int(day.timeIntervalSince1970))])
    let history = TaskRecord(id: UUID(), attributes: ["status": "completed", "description": "History", "scheduled": String(Int(day.timeIntervalSince1970))])
    let store = TaskStore(manager: TaskManager(replica: CaptureReplica()), directory: FileManager.default.temporaryDirectory)
    store.query = .today
    store.plannerDay = day
    store.tasks = [first, external, second, history]
    #expect(store.activateSelectionGesture(startingAt: first.id))
    #expect(store.selectedTaskIDs == [first.id])
    #expect(!store.beginTaskDrag(id: first.id))
    store.endSelectionGesture()
    #expect(store.isSelectingTasks)
    store.moveDay(by: 1)
    #expect(store.displayedDay == day)
    store.selectedTaskIDs = [second.id, first.id]
    #expect(!store.beginTaskDrag(id: external.id))
    #expect(!store.beginTaskDrag(id: history.id))
    #expect(store.selectedTaskIDs == [first.id, second.id])
    #expect(store.beginTaskDrag(id: second.id))
    #expect(store.taskDrag?.ids == [first.id, second.id])
    store.taskDrag?.cross(external.id)
    #expect(store.tasks == [first, external, second, history])
    #expect(store.selectedTaskIDs == [first.id, second.id])
    store.moveDay(by: 1)
    #expect(store.displayedDay == day)
    store.taskDrag = nil
    store.endTaskSelection()
    #expect(!store.beginTaskDrag(id: history.id))
    #expect(store.beginTaskDrag(id: first.id))
    #expect(store.taskDrag?.ids == [first.id])
}

@MainActor @Test func reloadAnimatesOnlyChangesToVisibleRowOrderOrMembershipOnTheSamePage() async throws {
    let replica = CaptureReplica()
    let store = TaskStore(manager: TaskManager(replica: replica), directory: FileManager.default.temporaryDirectory)
    let first = try await replica.create(id: UUID(), attributes: ["description": "First", "status": "pending", "entry": "1"])
    store.selectWorkspaceView(.inbox)
    await store.reload()
    #expect(store.rowAnimationGeneration == 0)

    let second = try await replica.create(id: UUID(), attributes: ["description": "Second", "status": "pending", "entry": "2"])
    await store.reload()
    #expect(store.visibleTasks.map(\.id) == [second.id, first.id])
    #expect(store.rowAnimationGeneration == 1)
    _ = try await replica.update(id: first.id, changes: ["entry": "3"])
    await store.reload()
    #expect(store.visibleTasks.map(\.id) == [first.id, second.id])
    #expect(store.rowAnimationGeneration == 2)
    _ = try await replica.update(id: first.id, changes: ["description": "Renamed"])
    await store.reload()
    #expect(store.visibleTasks.first?.description == "Renamed")
    #expect(store.rowAnimationGeneration == 2)
    _ = try await replica.update(id: second.id, changes: ["status": "completed"])
    await store.reload()
    #expect(store.rowAnimationGeneration == 3)

    store.selectWorkspaceView(.today)
    await store.reload()
    #expect(store.visibleTasks.isEmpty)
    #expect(store.rowAnimationGeneration == 3)
}

@MainActor @Test func workspaceSwitchKeepsThePreviousPageUntilItsReplacementIsReady() async throws {
    let replica = CaptureReplica()
    let manager = TaskManager(replica: replica)
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    let day = store.displayedDay
    let planned = try await manager.create(TaskDraft(description: "Planned", attributes: ["scheduled": String(Int(day.timeIntervalSince1970))]))
    store.selectWorkspaceView(.inbox)
    await store.reload()
    #expect(store.selectedWorkspaceView == .inbox)
    #expect(store.visibleTasks.isEmpty)

    store.browseDay(day)
    #expect(store.selectedWorkspaceView == .inbox)
    await store.reload()
    #expect(store.isDayPage)
    #expect(store.visibleTasks.map(\.id) == [planned.id])

    store.selectWorkspaceView(.inbox)
    await replica.beforeRead { @MainActor in
        #expect(store.isDayPage)
        #expect(store.visibleTasks.map(\.id) == [planned.id])
        store.selectWorkspaceView(.project(UTF8String("Work")))
    }
    await store.reload()
    #expect(store.isDayPage)
    #expect(store.visibleTasks.map(\.id) == [planned.id])
    await store.beginCapture(reduceMotion: true)
    #expect(store.projectSelection == .project("Work"))
    #expect(store.rowEditing?.draft.taskDraft.project == "Work")
    #expect(store.visibleTasks.isEmpty)
}

@MainActor @Test func browsingWithAPrefetchedPagePublishesItsRowsWithItsDate() async throws {
    let day = Calendar.autoupdatingCurrent.startOfDay(for: Date())
    let next = Calendar.autoupdatingCurrent.date(byAdding: .day, value: 1, to: day)!
    let manager = TaskManager(replica: CaptureReplica())
    let today = try await manager.create(TaskDraft(description: "Today", attributes: ["scheduled": String(Int(day.timeIntervalSince1970))]))
    let tomorrow = try await manager.create(TaskDraft(description: "Tomorrow", attributes: ["scheduled": String(Int(next.timeIntervalSince1970))]))
    let store = TaskStore(manager: manager, directory: FileManager.default.temporaryDirectory)
    store.selectWorkspaceView(.today)
    await store.reload()
    #expect(store.visibleTasks.contains(where: { $0.id == today.id }))
    let cachedTasks = try await manager.dayPage(on: next)
    store.browseDay(next, cachedPage: TaskPlannerDay(tasks: cachedTasks))
    #expect(store.displayedDay == next)
    #expect(store.visibleTasks.map(\.id) == [tomorrow.id])
    _ = try await manager.delete(id: tomorrow.id)
    await store.reload()
    #expect(store.visibleTasks.isEmpty)
    #expect(store.rowAnimationGeneration == 1)
    store.browseDay(day)
    #expect(store.displayedDay == next)
    #expect(store.visibleTasks.isEmpty)
    await store.reload()
    #expect(store.displayedDay == day)
    #expect(store.visibleTasks.map(\.id) == [today.id])
    #expect(store.rowAnimationGeneration == 1)

    let paging = TaskDayPaging()
    paging.drag(distance: -80, width: 400, store: store)
    paging.settle(distance: -150, velocity: -600, width: 400, store: store, reduceMotion: true, cancelled: false)
    #expect(store.displayedDay == day)
    #expect(store.visibleTasks.map(\.id) == [today.id])
    let jump = try #require(paging.pendingJump)
    await paging.prepare(jump, store: store, source: PlannerCalendarSource())
    #expect(store.displayedDay == next)
    #expect(store.visibleTasks.isEmpty)
}

@MainActor @Test func plannerRetargetsUnfinishedSnapsAndBoundsDistantJumpsToOnePage() async throws {
    let store = TaskStore(manager: TaskManager(replica: CaptureReplica()), directory: FileManager.default.temporaryDirectory)
    var completions: [() -> Void] = []
    let paging = TaskDayPaging { move, finish in
        move()
        completions.append(finish)
    }
    let today = store.displayedDay
    func day(_ distance: Int) throws -> Date {
        try #require(Calendar.current.date(byAdding: .day, value: distance, to: today))
    }

    for distance in 1...3 {
        paging.drag(distance: -80, width: 400, store: store)
        paging.settle(distance: -150, velocity: -600, width: 400, store: store, reduceMotion: false, cancelled: false)
        #expect(paging.preview?.day == (try day(distance)))
        #expect(store.displayedDay == (try day(distance - 1)))
    }
    for distance in [-10, 14] {
        paging.navigate(to: try day(distance), store: store, reduceMotion: false)
        if let jump = paging.pendingJump { await paging.prepare(jump, store: store, source: PlannerCalendarSource()) }
        let snap = try #require(paging.snap)
        #expect(paging.preview?.day == (try day(distance)))
        #expect(snap.to == (distance < 0 ? 1 : -1))
        #expect(paging.preview?.side == -snap.to)
        for step in 0...20 {
            let position = snap.position(at: snap.start + Double(step) * 0.02)
            #expect((min(snap.from, snap.to)...max(snap.from, snap.to)).contains(position))
        }
    }
    paging.drag(distance: 90, width: 400, store: store)
    paging.settle(distance: 155, velocity: 500, width: 400, store: store, reduceMotion: true, cancelled: false)
    for finish in completions.reversed() { finish() }
    #expect(store.displayedDay == (try day(13)))
    #expect(paging.preview == nil)
    #expect(paging.offset == 0)
}

@MainActor @Test func returningToUncachedTodayWaitsForCalendarBeforeShowingTasks() async throws {
    let store = TaskStore(manager: TaskManager(replica: CaptureReplica()), directory: FileManager.default.temporaryDirectory)
    let today = Calendar.current.startOfDay(for: store.currentDate)
    let distant = try #require(Calendar.current.date(byAdding: .day, value: 7, to: today))
    let task = try await store.manager.create(TaskDraft(description: "Today's task", attributes: ["scheduled": String(Int(today.timeIntervalSince1970))]))
    await store.reload()
    store.browseDay(distant, cachedPage: TaskPlannerDay(tasks: []))
    var complete: (() -> Void)?
    let paging = TaskDayPaging { move, finish in move(); complete = finish }
    paging.pages[today] = TaskPlannerDay(tasks: [task])
    paging.navigate(to: today, store: store, reduceMotion: false)
    #expect(paging.preview == nil)
    #expect(complete == nil)
    #expect(store.displayedDay == distant)
    let jump = try #require(paging.pendingJump)
    await paging.prepare(jump, store: store, source: PlannerCalendarSource())
    #expect(paging.preview?.day == today)
    #expect(paging.calendars[today]?.events.map(\.event.eventID) == ["meeting"])
    #expect(paging.pages[today]?.tasks.map(\.id) == [task.id])
    let finish = try #require(complete)
    finish()
    #expect(store.displayedDay == today)
    #expect(store.visibleTasks.map(\.id) == [task.id])
    #expect(paging.calendars[today]?.events.count == 1)
}

private struct PlannerCalendarSource: CalendarEventSource {
    func authorization() async -> CalendarReadAuthorization { .fullAccess }
    func requestReadAccess() async throws {}
    func calendars() async throws -> [CalendarSnapshot] {
        [CalendarSnapshot(calendarID: "work", title: "Work", sourceTitle: "Local")]
    }
    func events(in window: DateInterval) async throws -> [CalendarEventSnapshot] {
        [CalendarEventSnapshot(calendarID: "work", eventID: "meeting", title: "Meeting", calendarTitle: "Work",
                               start: window.start, end: window.end, isAllDay: true)]
    }
}
