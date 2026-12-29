import Foundation
import Observation
import TskCore
import TskNative

@MainActor @Observable
final class TaskStore {
    let manager: TaskManager
    let directory: URL
    var tasks: [TaskRecord] = []
    private(set) var ghostOccurrences: [TaskGhostOccurrence] = []
    var taskDrag: TaskDragSession?
    var isTaskDragLifted = false
    #if DEBUG
    var taskDragProof = ""
    #endif
    var selectedWorkspaceView: WorkspaceView = .today
    private(set) var inboxCount = 0
    var allTasks: [TaskRecord] = [] {
        didSet { inboxCount = allTasks.count { TaskQuery.inbox.includes($0) } }
    }
    var query: TaskQuery = .today
    var plannerDay: Date?
    var displayedDay: Date { Calendar.autoupdatingCurrent.startOfDay(for: plannerDay ?? currentDate) }
    var isDayPage: Bool { query == .today }

    func browseDay(_ day: Date, cachedPage: TaskPlannerDay? = nil) {
        guard taskDrag == nil, selectedTaskIDs.isEmpty, !isSelectionPressActive, rowEditing == nil, !isSaving else { return }
        let nextDay = Calendar.autoupdatingCurrent.startOfDay(for: day)
        let target = Calendar.autoupdatingCurrent.isDate(nextDay, inSameDayAs: currentDate) ? nil : nextDay
        captureConfirmation = nil
        guard let cachedPage else {
            selectWorkspaceView(.today, day: target)
            return
        }
        show(.workspace(.today, day: target))
        tasks = cachedPage.tasks
        ghostOccurrences = cachedPage.ghostOccurrences
        loadedContext = completionContext
    }

    func moveDay(by offset: Int) {
        guard isDayPage, !isSelectingTasks,
              let day = Calendar.autoupdatingCurrent.date(byAdding: .day, value: offset, to: displayedDay) else { return }
        browseDay(day)
    }

    private var linkedTaskID: UUID?
    var projectSelection: TaskProjectSelection = .all
    private(set) var workspaceProjects = ProjectTree([])
    var availableProjects: [String] = [] {
        didSet { workspaceProjects = ProjectTree(availableProjects) }
    }
    var error: String?
    private var taskActionPanels: Set<UUID> = []
    @ObservationIgnored private var taskActionCommit: (id: UUID, save: @MainActor () async -> Bool)?
    @ObservationIgnored private weak var taskActionSource: TaskStore?

    var presentedTaskPanels: Set<UUID> {
        get { taskActionSource?.presentedTaskPanels ?? taskActionPanels }
        set {
            if let taskActionSource { taskActionSource.presentedTaskPanels = newValue }
            else { taskActionPanels = newValue }
        }
    }

    var taskActionDraftCommit: (id: UUID, save: @MainActor () async -> Bool)? {
        get { taskActionSource?.taskActionDraftCommit ?? taskActionCommit }
        set {
            if let taskActionSource { taskActionSource.taskActionDraftCommit = newValue }
            else { taskActionCommit = newValue }
        }
    }

    struct NavigationLocation: Equatable {
        let workspace: WorkspaceView
        let query: TaskQuery
        let project: TaskProjectSelection
        let plannerDay: Date?

        static func workspace(_ view: WorkspaceView, day: Date? = nil) -> Self {
            let project: TaskProjectSelection
            switch view {
            case .project(let path): project = path.map { .project($0.rawValue) } ?? .unassigned
            default: project = .all
            }
            return Self(workspace: view, query: view.query, project: project, plannerDay: day)
        }
    }
    private var pendingLocation: NavigationLocation?
    private var currentLocation: NavigationLocation {
        NavigationLocation(workspace: selectedWorkspaceView, query: query, project: projectSelection, plannerDay: plannerDay)
    }
    var requestedLocation: NavigationLocation {
        let location = pendingLocation ?? currentLocation
        guard location.query == .today, location.plannerDay == nil else { return location }
        return .workspace(.today, day: Calendar.autoupdatingCurrent.startOfDay(for: currentDate))
    }
    var navigationReturn: NavigationLocation?
    var navigationTitle: String?

    func openNavigation(_ destination: TaskNavigationDestination) async throws {
        if navigationReturn == nil {
            navigationReturn = currentLocation
        }
        endTaskSelection()
        captureConfirmation = nil
        show(.workspace(destination.view.workspace))
        query = destination.view.query
        navigationTitle = destination.title
        tasks = destination.snapshot.listTasks
        ghostOccurrences = destination.snapshot.ghostOccurrences
        loadedContext = completionContext
        allTasks = destination.snapshot.allTasks
        availableProjects = destination.snapshot.projects
        nextFilterEvaluation = destination.snapshot.nextEvaluation
        error = nil
        if let task = destination.task {
            expandRow(task)
            guard let row = rowEditing, row.draft.original.id == task.id else {
                throw TaskActionError.navigationFailed("The task could not be expanded in its containing list.")
            }
            await row.setExpanded(true, reduceMotion: true)
        }
    }

    func returnFromNavigation() async -> Bool {
        guard await prepareForTaskActionNavigation(), let location = navigationReturn else { return false }
        pendingLocation = location
        await reload()
        return navigationReturn == nil
    }

    func prepareForTaskActionNavigation() async -> Bool {
        guard !isSaving else { error = "A task is still saving. Try the URL again after it finishes."; return false }
        let allowed = taskActionDraftCommit.map { Set([$0.id]) } ?? []
        guard presentedTaskPanels.subtracting(allowed).isEmpty else {
            error = "Finish the current editing panel before opening a task URL."
            return false
        }
        if let commit = taskActionDraftCommit, !(await commit.save()) { return false }
        return await saveRowForTaskActionNavigation()
    }

    func saveRowForTaskActionNavigation() async -> Bool {
        guard !isSaving else { error = "A task is still saving. Try again after it finishes."; return false }
        if let row = rowEditing, row.isCapture, row.draft.taskDraft.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            row.error = TaskManagementError.emptyDescription.localizedDescription
            error = row.error
            return false
        }
        if let row = rowEditing, !(await row.saveAndCollapse(in: self, reduceMotion: true, includingParameter: true)) {
            error = row.error ?? error ?? "The current task is still saving or its editing panel is open."
            return false
        }
        return true
    }

    var isSaving = false
    var isLoading = false
    private let fixedDate: Date?
    var currentDate: Date { fixedDate ?? Date() }
    var nextDayBoundary: Date? { fixedDate == nil ? Calendar.autoupdatingCurrent.dateInterval(of: .day, for: currentDate)?.end : nil }
    let completionFeedback = TaskCompletionFeedback()
    #if DEBUG
    var selectionGestureProof = ""
    #endif
    var isSelectionPressActive = false
    var taskSelectionGeneration = 0
    private(set) var isSelectingTasks = false
    var selectedTaskIDs: Set<UUID> = [] {
        didSet {
            let selecting = !selectedTaskIDs.isEmpty
            if isSelectingTasks != selecting { isSelectingTasks = selecting }
            if !selecting {
                selectionChanges = TaskSelectionChanges()
                selectionPicker = nil
                error = nil
            }
        }
    }
    var selectionChanges = TaskSelectionChanges() {
        didSet { error = nil }
    }
    enum SelectionPicker: Hashable {
        case date(TaskDateField)
        case tags
    }
    var selectionPicker: SelectionPicker?
    var isSelectionGestureActive = false
    @ObservationIgnored private var selectionSweep: TaskSelectionSweep?
    var selectionGestureTasks: [TaskRecord]?
    var rowEditing: TaskRowEditing?
    var captureConfirmation: TaskRecord?
    var captureTask: TaskRecord? {
        guard let editing = rowEditing, editing.isCapture, editing.context == completionContext else { return nil }
        return editing.draft.original
    }

    func activateSelectionGesture(startingAt initial: UUID) -> Bool {
        guard !isSaving, !isSelectionGestureActive, rowEditing == nil, taskDrag == nil, selectionPicker == nil else { return false }
        let tasks = visibleTasks
        guard let sweep = TaskSelectionSweep(in: tasks, from: selectedTaskIDs, startingAt: initial) else { return false }
        pendingLocation = nil
        selectionGestureTasks = tasks
        selectionSweep = sweep
        isSelectionGestureActive = true
        selectedTaskIDs = sweep.selection
        return true
    }

    func enterSelectionRows(_ visits: [TaskSelectionVisit]) -> Bool {
        for visit in visits { selectionSweep?.enter(visit) }
        guard let updated = selectionSweep?.selection, updated != selectedTaskIDs else { return false }
        selectedTaskIDs = updated
        return true
    }

    func endSelectionGesture() {
        isSelectionGestureActive = false
        selectionSweep = nil
        selectionGestureTasks = nil
    }

    func endTaskSelection() {
        isSelectionPressActive = false
        taskSelectionGeneration += 1
        selectedTaskIDs = []
        selectionPicker = nil
        selectionChanges = TaskSelectionChanges()
        error = nil
        endSelectionGesture()
    }

    func scheduleSelection(on day: Date, didSchedule: () -> Void) async {
        guard !isSaving, !isSelectionGestureActive, !isSelectionPressActive, !selectedTaskIDs.isEmpty else { return }
        let ordered = visibleTasks.filter { selectedTaskIDs.contains($0.id) }.map(\.id)
        let remaining = selectedTaskIDs.subtracting(ordered).sorted { $0.uuidString < $1.uuidString }
        let generation = taskSelectionGeneration
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await manager.schedule(ids: ordered + remaining, change: .intent(.init(date: day, hasTime: false)))
            if generation == taskSelectionGeneration {
                didSchedule()
                endTaskSelection()
            }
            await reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func beginCapture(reduceMotion: Bool) async {
        guard !isSaving else { return }
        if pendingLocation != nil {
            await reload()
            guard pendingLocation == nil, !isSaving else { return }
        }
        if let editing = rowEditing {
            guard !editing.isCapture, await editing.saveAndCollapse(in: self, reduceMotion: reduceMotion) else { return }
        }
        guard rowEditing == nil else { return }
        endTaskSelection()
        captureConfirmation = nil
        rowEditing = TaskRowEditing(capturing: makeCaptureDraft(), context: completionContext, tasks: visibleTasks, ghosts: visibleGhostOccurrences, now: currentDate)
    }

    func makeCaptureDraft() -> TaskRowDraft {
        let context: TaskCaptureContext
        if isDayPage { context = displayedDay < Calendar.autoupdatingCurrent.startOfDay(for: currentDate) ? .inbox : .day(displayedDay) }
        else if let name = projectSelection.projectName { context = .project(name) }
        else { context = .inbox }
        return TaskRowDraft(capturing: context)
    }

    func confirmCapture(_ task: TaskRecord) {
        captureConfirmation = task
        Task {
            try? await Task.sleep(for: .seconds(3))
            if captureConfirmation?.id == task.id { captureConfirmation = nil }
        }
    }
    var completionContext: TaskCompletionFeedback.Context {
        .init(query: query, project: projectSelection, plannerDay: isDayPage ? displayedDay : nil)
    }
    var visibleTasks: [TaskRecord] {
        if let taskDrag { return taskDrag.tasks }
        if let selectionGestureTasks { return selectionGestureTasks }
        if let rowEditing, rowEditing.context == completionContext { return rowEditing.tasks }
        return currentViewTasks
    }
    var currentViewTasks: [TaskRecord] { completionFeedback.visibleTasks(tasks, context: completionContext) }

    var visibleGhostOccurrences: [TaskGhostOccurrence] {
        guard isDayPage else { return [] }
        if let rowEditing, rowEditing.context == completionContext { return rowEditing.ghosts }
        return ghostOccurrences
    }

    func expandRow(_ task: TaskRecord, rowID: String? = nil, ghost: TaskGhostOccurrence? = nil) {
        guard !isSelectionPressActive, !isSelectingTasks, rowEditing == nil, !isSaving,
              ghost.map({ visibleGhostOccurrences.contains($0) }) ?? visibleTasks.contains(where: { $0.id == task.id })
        else { return }
        pendingLocation = nil
        let draft = ghost.map { TaskRowDraft(ghost: $0) } ?? TaskRowDraft(task: task)
        rowEditing = TaskRowEditing(draft: draft, rowID: rowID ?? "task-" + task.id.uuidString,
                                   context: completionContext, tasks: visibleTasks, ghosts: visibleGhostOccurrences, now: currentDate)
    }
    private var reloadGeneration = 0
    @ObservationIgnored private var loadedContext: TaskCompletionFeedback.Context?
    private(set) var rowAnimationGeneration = 0

    private var visibleRowIDs: [TaskPlannerDay.Row.ID] {
        let ghosts = visibleGhostOccurrences
        if ghosts.isEmpty { return visibleTasks.map { .task($0.id) } }
        return TaskPlannerDay(tasks: visibleTasks, ghostOccurrences: ghosts).rows(on: displayedDay).map(\.id)
    }

    var nextFilterEvaluation: Date?
    var filterRefreshGeneration = 0

    func selectWorkspaceView(_ view: WorkspaceView, day: Date? = nil) {
        endTaskSelection()
        let location = NavigationLocation.workspace(view, day: day)
        pendingLocation = location == currentLocation ? nil : location
    }

    private func show(_ location: NavigationLocation) {
        selectedWorkspaceView = location.workspace
        query = location.query
        projectSelection = location.project
        plannerDay = location.plannerDay
        navigationTitle = nil
        pendingLocation = nil
    }

    init() throws {
        let testName = ProcessInfo.processInfo.environment["TSK_TEST_REPLICA_NAME"]
        directory = try TaskChampionSession.directory(testName: testName)
        let fixed = testName.flatMap { _ in ProcessInfo.processInfo.environment["TSK_TEST_NOW"] }.flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
        fixedDate = fixed
        manager = TaskChampionSession.makeManager(directory: directory, now: { fixed ?? Date() })
    }

    init(manager: TaskManager, directory: URL) {
        self.manager = manager
        self.directory = directory
        fixedDate = nil
    }

    private init(manager: TaskManager, directory: URL, fixedDate: Date?) {
        self.manager = manager
        self.directory = directory
        self.fixedDate = fixedDate
        query = .all
    }

    func linkedTaskStore(for taskID: UUID) -> TaskStore {
        let store = TaskStore(manager: manager, directory: directory, fixedDate: fixedDate)
        store.linkedTaskID = taskID
        store.taskActionSource = taskActionSource ?? self
        return store
    }

    func observeParticipantChanges() async {
        do {
            var prior: TaskChangeVersion?
            for try await version in await manager.changeUpdates() {
                if Task.isCancelled { return }
                await reload()
                if let prior, prior.tasks != version.tasks, version.taskOrigin == .local { await manager.requestSynchronization(trigger: .backgroundOpportunity) }
                prior = version
            }
        } catch {
            await reload()
            self.error = "Participant refresh failed: " + error.localizedDescription
        }
    }

    func reload() async {
        reloadGeneration += 1
        let generation = reloadGeneration
        let request = requestedLocation
        isLoading = pendingLocation == nil
        defer { if generation == reloadGeneration { isLoading = false } }
        var rolloverError: String?
        do { try await manager.rollOverUntimedScheduledTasks() }
        catch { rolloverError = error.localizedDescription }
        guard !Task.isCancelled else { return }
        do {
            let snapshot: TaskViewSnapshot
            if let day = request.plannerDay { snapshot = try await manager.dayPageSnapshot(on: day) }
            else { snapshot = try await manager.viewSnapshot(query: request.query, project: request.project) }
            guard !Task.isCancelled, generation == reloadGeneration, requestedLocation == request else { return }
            if let pendingLocation {
                if navigationReturn == pendingLocation { navigationReturn = nil }
                show(pendingLocation)
            }
            let previousRows = loadedContext == completionContext && !isSaving ? visibleRowIDs : nil
            tasks = linkedTaskID.map { id in snapshot.listTasks.filter { $0.id == id } } ?? snapshot.listTasks
            ghostOccurrences = snapshot.ghostOccurrences
            loadedContext = completionContext
            if let previousRows, previousRows != visibleRowIDs { rowAnimationGeneration += 1 }
            if isSelectingTasks, !isSelectionGestureActive {
                selectedTaskIDs.formIntersection(tasks.lazy.filter(\.canComplete).map(\.id))
            }
            allTasks = snapshot.allTasks
            availableProjects = snapshot.projects
            nextFilterEvaluation = fixedDate == nil ? snapshot.nextEvaluation : nil
            filterRefreshGeneration += 1
            error = rolloverError
        } catch {
            guard !Task.isCancelled, generation == reloadGeneration, requestedLocation == request else { return }
            self.error = error.localizedDescription
        }
    }

    func changeProject(_ source: String, to destination: String?) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            if let destination { try await manager.renameProject(source, to: destination) }
            else { try await manager.deleteProject(source) }
            if let location = navigationReturn, case .project = location.workspace {
                let project = location.project.replacingProjectPath(source, with: destination)
                if project != location.project {
                    navigationReturn = NavigationLocation(workspace: .project(project.projectName.map(UTF8String.init(_:))),
                                                          query: location.query, project: project, plannerDay: location.plannerDay)
                }
            }
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func complete(id: UUID) async -> TaskRecord? {
        await perform { try await $0.complete(id: id) }
    }

    func reopen(id: UUID) async -> TaskRecord? {
        await perform { try await $0.reopen(id: id) }
    }

    func completeFromList(id: UUID, animated: Bool = true) async -> TaskRecord? {
        guard !isSelectionPressActive, !isSaving, let task = visibleTasks.first(where: { $0.id == id }), task.canComplete else { return nil }
        let context = completionContext
        return await completionFeedback.complete(task: task, visibleTasks: visibleTasks, context: context, animated: animated,
            shouldRemove: { self.completionContext == context && !self.tasks.contains { $0.id == id } },
            operation: { await self.complete(id: id) })
    }

    func perform(whileReloading: @MainActor (TaskRecord) async -> Void = { _ in },
                 _ action: @Sendable (TaskManager) async throws -> TaskRecord) async -> TaskRecord? {
        guard !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        let actionTrace = TaskParticipantDiagnostics.begin("taskstore.mutation")
        defer { TaskParticipantDiagnostics.end("taskstore.mutation", id: actionTrace) }
        do {
            let managerTrace = TaskParticipantDiagnostics.begin("taskstore.manager-action")
            let saved: TaskRecord
            do {
                defer { TaskParticipantDiagnostics.end("taskstore.manager-action", id: managerTrace) }
                saved = try await action(manager)
            }
            let refreshTrace = TaskParticipantDiagnostics.begin("taskstore.refresh-after-mutation")
            defer { TaskParticipantDiagnostics.end("taskstore.refresh-after-mutation", id: refreshTrace) }
            allTasks.removeAll { $0.id == saved.id }
            allTasks.append(saved)
            let index = tasks.firstIndex { $0.id == saved.id } ?? 0
            tasks.removeAll { $0.id == saved.id }
            if query.includes(saved, now: currentDate) && projectSelection.includes(saved) { tasks.insert(saved, at: min(index, tasks.count)) }
            if !saved.project.isEmpty, !availableProjects.contains(where: { UTF8String($0) == UTF8String(saved.project) }) {
                availableProjects.append(saved.project)
                availableProjects.sort { UTF8String($0) < UTF8String($1) }
            }
            error = nil
            async let transition: Void = whileReloading(saved)
            let reloadTrace = TaskParticipantDiagnostics.begin("taskstore.reload-after-mutation")
            await reload()
            TaskParticipantDiagnostics.end("taskstore.reload-after-mutation", id: reloadTrace)
            await transition
            return saved
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

extension TaskStore {
    var taskDragContext: TaskDragContext? {
        if isDayPage { return .day(displayedDay) }
        if case .project(let name) = projectSelection, query == .unfinished { return .project(name) }
        return nil
    }

    var canDragTasks: Bool { taskDragContext != nil && taskDrag == nil && (!isSelectingTasks || !selectedTaskIDs.isEmpty) && !isSelectionGestureActive && !isSelectionPressActive && selectionPicker == nil && !isSaving && rowEditing == nil }

    func beginTaskDrag(id: UUID) -> Bool {
        guard canDragTasks, let context = taskDragContext, !isSelectingTasks || selectedTaskIDs.contains(id) else { return false }
        do {
            taskDrag = try TaskDragSession(tasks: visibleTasks, ids: isSelectingTasks ? Array(selectedTaskIDs) : [id], context: context)
            pendingLocation = nil
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func finishTaskDrop() async {
        guard let drag = taskDrag, !isSaving else { return }
        isSaving = true
        defer { isTaskDragLifted = false; taskDrag = nil; isSaving = false }
        do {
            _ = try await manager.drop(drag)
            error = nil
            await reload()
        } catch { self.error = error.localizedDescription }
    }
}
