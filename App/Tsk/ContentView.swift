import Portal
import SwiftUI
import TskCore
import TskNative
import EventKit

struct ContentView: View {
    @Namespace private var projectTitles
    @State private var projectTitleFrame = CGRect.zero

    private enum ProjectAction {
        case rename(String), delete(String)

        var title: String {
            switch self {
            case .rename: "Rename or move project"
            case .delete: "Delete project?"
            }
        }
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(TaskURLController.self) private var automation
    @State private var dayPaging = TaskDayPaging()
    @State private var store: TaskStore
    @State private var synchronization: SynchronizationStore
    @State private var opportunities: SynchronizationOpportunities
    @State private var calendar: TodayCalendarController
    @State private var daySheetSuspended = false
    @State private var daySheetPresented = false
    @State private var keyboardVisible = false
    @State private var isShowingSettings = false
    @State private var linkedStore: TaskStore?
    @State private var selectedTaskID: UUID?
    @State private var path: [UUID] = []
    @State private var linkedTaskPresentationID = UUID()
    @State private var projectPath = NavigationPath()
    @State private var taskActionReturnPaths: (tasks: [UUID], projects: NavigationPath, selected: UUID?)?
    @State private var isRequestingCapture = false
    @State private var projectAction: ProjectAction?
    @State private var projectName = ""

    init(store: TaskStore) {
        _store = State(initialValue: store)
        _calendar = State(initialValue: TodayCalendarController(manager: store.manager))
        _synchronization = State(initialValue: SynchronizationStore(manager: store.manager, directory: store.directory))
        _opportunities = State(initialValue: SynchronizationOpportunities(manager: store.manager))
    }

    private var workspaceWithEditor: some View {
        calendarWorkspace
            .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
                guard let editing = store.rowEditing, editing.isExpanded,
                      tap.location.y < editing.viewport.maxY,
                      !editing.bounds.contains(tap.location) else { return }
                closeRow()
            }, including: store.rowEditing == nil ? .subviews : .all)
            .overlay {
                TaskRowDismissalOverlay(editing: store.rowEditing, close: { closeRow() })
            }
    }

    private var presentsDaySheet: Binding<Bool> {
        Binding(get: {
            let editing = footerStore.rowEditing
            let hidesForKeyboard = editing?.isCapture != false && (keyboardVisible || editing?.isTextInputActive == true)
            return editing?.parameter == nil && editing?.scopeChoice == nil &&
                !hidesForKeyboard && !isRequestingCapture && !isShowingSettings && !daySheetSuspended &&
                automation.findResults == nil && automation.message == nil && projectAction == nil
        }, set: { _ in })
    }

    private var daySheet: TaskDayNavigator {
        let openDay: ((Date) -> Void)? = selectedTaskID == nil ? nil : { day in openPlannerDayFromLinkedTask(day) }
        return TaskDayNavigator(store: footerStore, paging: dayPaging, controls: footerControls, openPlannerDay: openDay)
    }

    var body: some View {
        workspaceWithEditor
            .sheet(isPresented: presentsDaySheet, onDismiss: {
                daySheetPresented = false
                dayPaging.isCalendarVisible = false
                if isRequestingCapture { beginCapture() }
            }) {
                daySheet.onAppear { daySheetPresented = true }
            }
            .environment(\.workspaceDaySheetPresented, daySheetPresented)
            .environment(\.workspaceKeyboardVisible, keyboardVisible)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in keyboardVisible = false }
            .onPreferenceChange(TaskDaySheetSuspended.self) { daySheetSuspended = $0 }
            .environment(\.taskRowActions, TaskRowActions(close: { closeRow() }))
            .alert(projectAction?.title ?? "", isPresented: Binding(
                get: { projectAction != nil },
                set: { if !$0 { projectAction = nil } }
            ), presenting: projectAction) { action in
                switch action {
                case .rename(let source):
                    TextField("Full project path", text: $projectName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save") { changeProject(source, to: projectName) }
                        .disabled(projectName.isEmpty || UTF8String(projectName) == UTF8String(source))
                case .delete(let source):
                    Button("Delete", role: .destructive) { changeProject(source, to: nil) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { action in
                switch action {
                case .rename: Text("Edit the full path to rename or move this project and its subprojects.")
                case .delete(let source): Text("Tasks in \(source) will keep their history but have no project. Subprojects and their tasks stay as they are.")
                }
            }
    }

    private func closeRow(after: (() -> Void)? = nil) {
        guard let editing = store.rowEditing else { return }
        Task {
            guard !isRequestingCapture else { return }
            if await editing.saveAndCollapse(in: store, reduceMotion: reduceMotion) { after?() }
        }
    }

    private func showLinkedTask(_ task: TaskRecord) {
        selectedTaskID = task.id
        if isProjectWorkspace { projectPath.append(task.id) }
        else { path = [task.id] }
    }

    private var isProjectWorkspace: Bool { store.selectedWorkspaceView == .projects }

    private var workspaceSelection: Binding<WorkspaceView> {
        Binding(get: { store.selectedWorkspaceView }, set: { view in
            let select = {
                dayPaging.reset()
                resetNavigation()
                store.selectWorkspaceView(view)
            }
            if store.rowEditing != nil { closeRow(after: select) }
            else { select() }
        })
    }

    private func resetNavigation() {
        projectPath = NavigationPath()
        selectedTaskID = nil
        path = []
    }

    private var workspaceContent: some View {
        Group {
            if isProjectWorkspace {
                projectsWorkspace
            } else {
                tasksWorkspace
            }
        }
    }

    private var footerStore: TaskStore { selectedTaskID == nil ? store : linkedStore ?? store }

    private var footerControls: TaskWorkspaceControls {
        selectedTaskID == nil ? workspaceControls : TaskWorkspaceControls(workspace: nil, capture: capture)
    }

    private var workspaceControls: TaskWorkspaceControls {
        TaskWorkspaceControls(workspace: store.navigationReturn == nil ? workspaceSelection : nil, capture: capture)
    }

    private var tasksWorkspace: some View {
        NavigationStack(path: $path) {
            taskList()
                .navigationDestination(for: UUID.self) { id in taskDestination(id) }
        }
    }

    private var projectsWorkspace: some View {
        NavigationStack(path: $projectPath) {
            GeometryReader { _ in
                List {
                    TaskWorkspaceControls.projectChoices(store.workspaceProjects, titles: projectTitles) { path in
                        projectPath.append(path.map { TaskProjectSelection.project($0.rawValue) } ?? .unassigned)
                    }
                    if store.workspaceProjects.isEmpty {
                        Text("Add a project when creating or editing a task.")
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("projects-list")
                .contentMargins(.bottom, TaskWorkspaceFooter.reservedHeight, for: .scrollContent)
                .overlay(alignment: .bottom) {
                    TaskWorkspaceFooter(paging: dayPaging)
                }
            }
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                workspaceTitle("Projects")
                settingsToolbar
            }
            .navigationDestination(for: TaskProjectSelection.self) { project in
                taskList(project: project)
                    .onAppear { openProject(project) }
            }
            .navigationDestination(for: UUID.self) { id in
                taskDestination(id).onAppear { selectedTaskID = id }
            }
        }
        .onChange(of: projectPath) { _, value in
            guard isProjectWorkspace else { return }
            if value.isEmpty { store.projectSelection = .all }
            if value.count < 2 { selectedTaskID = nil }
        }
    }

    @ViewBuilder private func taskDestination(_ id: UUID) -> some View {
        TaskLinkedTaskList(source: store, taskID: id, dayPaging: dayPaging,
                           hasWorkspaceFooter: true, onStoreAppear: { linkedStore = $0 })
            .id(linkedTaskPresentationID)
    }

    private func openPlannerDayFromLinkedTask(_ day: Date) {
        Task {
            guard await store.prepareForTaskActionNavigation() else { return }
            resetNavigation()
            store.browseDay(day)
        }
    }

    private var editorSheets: some View {
        workspaceContent
        .sheet(isPresented: $isShowingSettings) {
            TaskSettingsView(store: store, calendar: calendar, synchronization: synchronization, backgroundError: opportunities.backgroundError) {
                Task { await TaskNotificationScheduler.shared.refresh(from: store.manager) }
            }.modifier(TaskWorkspacePanel(store: store))
        }
    }

    private var taskLifecycle: some View {
        editorSheets
        .task(id: TaskListSelection(external: store.navigationReturn != nil, location: store.requestedLocation)) {
            if store.navigationReturn == nil, let previous = taskActionReturnPaths {
                path = previous.tasks
                projectPath = previous.projects
                selectedTaskID = previous.selected
                taskActionReturnPaths = nil
            } else {
                selectedTaskID = nil
                path = []
            }
            await store.reload()
        }
        .task(id: scenePhase == .active ? store.filterRefreshGeneration : nil) {
            guard scenePhase == .active, let next = store.nextFilterEvaluation else { return }
            do {
                try await Task.sleep(for: .seconds(max(0.05, next.timeIntervalSinceNow)))
                await store.reload()
            } catch {}
        }
        .task {
            synchronization.startObserving(tasks: store)
            await synchronization.loadConfiguration()
            opportunities.start()
            await opportunities.foreground()
        }
    }

    private var participantLifecycle: some View {
        taskLifecycle
        .task(id: automation.taskToOpen?.id) {
            guard let task = automation.taskToOpen else { return }
            await store.reload()
            guard !Task.isCancelled else { return }
            linkedTaskPresentationID = UUID()
            showLinkedTask(task)
            automation.taskToOpen = nil
        }
        .task {
            automation.navigate = { destination in
                automation.findResults = nil
                if store.navigationReturn == nil {
                    taskActionReturnPaths = (path, projectPath, selectedTaskID)
                }
                resetNavigation()
                try await store.openNavigation(destination)
            }
            ForegroundTaskNavigation.shared.connect { action in
                try await automation.openForeground(action, in: store)
            }
            await automation.executePending(in: store)
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                await TaskNotificationScheduler.shared.refresh(from: store.manager)
                await store.observeParticipantChanges()
            }
        }
        .onChange(of: automation.deletedTaskID) { _, id in
            if let id, selectedTaskID == id {
                resetNavigation()
            }
        }
        .onChange(of: path) { _, newPath in selectedTaskID = newPath.last }
    }

    private var applicationLifecycle: some View {
        participantLifecycle
        .onChange(of: scenePhase) { _, phase in
            TaskUIBoundaryDiagnostics.event("calendar.scene", details: ["phase": String(describing: phase)])
            if phase == .active {
                Task {
                    await synchronization.loadConfiguration()
                    await opportunities.foreground()
                    await store.reload()
                }
            } else if phase == .background { opportunities.background() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in calendar.sourceChanged() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name.NSSystemTimeZoneDidChange)) { _ in
            calendar.sourceChanged()
            Task { await TaskNotificationScheduler.shared.refresh(from: store.manager) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task {
                await TaskNotificationScheduler.shared.refresh(from: store.manager)
                await store.reload()
                calendar.sourceChanged()
            }
        }
    }

    private var calendarWorkspace: some View {
        applicationLifecycle
        .task(id: displaysCalendar ? store.displayedDay : nil) {
            calendar.isDisplayingToday = displaysCalendar
            calendar.displayedDay = store.isDayPage ? store.displayedDay : nil
            if displaysCalendar { await calendar.refresh() }
        }
        .task(id: scenePhase == .active ? store.nextDayBoundary : nil) {
            guard scenePhase == .active, let next = store.nextDayBoundary else { return }
            do {
                try await Task.sleep(for: .seconds(max(1, next.timeIntervalSince(store.currentDate))))
                try Task.checkCancellation()
                await store.reload()
                if displaysCalendar { await calendar.refresh() }
            } catch {}
        }
    }

    private var displaysCalendar: Bool {
        scenePhase == .active && store.isDayPage
    }

    private var dayPageTitle: String? {
        guard store.isDayPage else { return nil }
        return Calendar.autoupdatingCurrent.isDate(store.displayedDay, inSameDayAs: store.currentDate)
            ? "Today" : store.displayedDay.formatted(.dateTime.weekday(.wide).day().month())
    }

    private func taskList(project: TaskProjectSelection? = nil) -> some View {
        let title = project.map { $0.projectName ?? "No project" } ?? dayPageTitle ?? store.navigationTitle ?? store.selectedWorkspaceView.title
        return TaskListView(store: store, calendar: calendar, dayPaging: dayPaging, hasWorkspaceFooter: true)
            .overlay {
                if let project {
                    GeometryReader { proxy in
                        Text(title)
                            .font(.headline)
                            .lineLimit(1)
                            .accessibilityHidden(true)
                            .frame(width: projectTitleFrame.width)
                            .sharedElementDestination(id: project, in: projectTitles)
                            .position(x: proxy.size.width / 2, y: projectTitleFrame.midY - proxy.frame(in: .global).minY)
                    }
                    .allowsHitTesting(false)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                workspaceTitle(title, project: project)
                projectToolbar
                settingsToolbar
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    if let saved = store.captureConfirmation {
                        Label("Saved: " + saved.description, systemImage: "checkmark.circle.fill")
                            .font(.callout).padding(8)
                            .accessibilityIdentifier("capture-confirmation")
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if let error = store.error, !store.isSelectingTasks, !store.tasks.isEmpty, store.rowEditing == nil, selectedTaskID == nil { errorBanner(error, retry: { Task { await store.reload() } }) }
                }
            }
    }

    @ToolbarContentBuilder private func workspaceTitle(_ title: String, project: TaskProjectSelection? = nil) -> some ToolbarContent {
        if store.navigationReturn != nil {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "chevron.backward") {
                    Task { _ = await store.returnFromNavigation() }
                }
                .accessibilityIdentifier("back-from-task-action")
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button("Inbox", systemImage: "tray") { workspaceSelection.wrappedValue = .inbox }
                    .badge(store.inboxCount)
                    .accessibilityIdentifier("open-inbox")
            }
        }
        ToolbarItem(placement: .title) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("workspace-title-text")
                .foregroundStyle(project == nil ? Color.primary : Color.clear)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    if project != nil { projectTitleFrame = frame }
                }
        }
    }

    @ToolbarContentBuilder private var settingsToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if store.isSelectingTasks {
                Button("Cancel selection", systemImage: "xmark") {
                    guard !store.isSelectionGestureActive else { return }
                    store.endTaskSelection()
                }
                    .labelStyle(.iconOnly)
                    .tint(.primary)
                    .disabled(store.isSaving)
                    .allowsHitTesting(!store.isSelectionGestureActive)
                    .accessibilityIdentifier("cancel-task-selection")
            } else {
                Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                    .accessibilityIdentifier("workspace-settings")
            }
        }
    }

    @ToolbarContentBuilder private var projectToolbar: some ToolbarContent {
        if !store.isSelectingTasks, let project = store.projectSelection.projectName,
           store.availableProjects.contains(where: { UTF8String($0) == UTF8String(project) }) {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Project options", systemImage: "ellipsis") {
                    Button("Rename or move…", systemImage: "pencil") {
                        projectName = project
                        projectAction = .rename(project)
                    }
                    if let restored = ProjectArchive.restoredPath(project) {
                        Button("Restore", systemImage: "arrow.uturn.backward") {
                            changeProject(project, to: restored)
                        }
                        .disabled(restored.isEmpty)
                    } else if let archived = ProjectArchive.archivedPath(project) {
                        Button("Archive", systemImage: "archivebox") {
                            changeProject(project, to: archived)
                        }
                    }
                    Button("Delete project…", systemImage: "trash", role: .destructive) {
                        projectAction = .delete(project)
                    }
                }
                .disabled(store.isSaving || store.rowEditing != nil || store.taskDrag != nil || store.isSelectionPressActive)
                .accessibilityIdentifier("project-options")
            }
        }
    }

    private func changeProject(_ source: String, to destination: String?) {
        Task {
            guard await store.changeProject(source, to: destination) else { return }
            guard store.projectSelection == .project(source) else {
                await store.reload()
                return
            }
            if isProjectWorkspace {
                projectPath = destination.map { NavigationPath([TaskProjectSelection.project($0)]) } ?? NavigationPath()
                store.projectSelection = destination.map(TaskProjectSelection.project) ?? .all
            } else {
                store.selectWorkspaceView(.project(destination.map(UTF8String.init(_:))))
            }
        }
    }

    private func errorBanner(_ error: String, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(error).font(.footnote)
            Button("Retry", action: retry)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial)
    }

    private func capture() {
        guard !isRequestingCapture, store.rowEditing?.isCapture != true else { return }
        let dismissSheet = presentsDaySheet.wrappedValue
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { isRequestingCapture = true }
        if !dismissSheet { beginCapture() }
    }

    private func beginCapture() {
        if store.rowEditing == nil {
            selectedTaskID = nil
            if isProjectWorkspace {
                if projectPath.isEmpty {
                    store.projectSelection = .unassigned
                    projectPath.append(TaskProjectSelection.unassigned)
                } else {
                    projectPath = NavigationPath([store.projectSelection])
                }
            } else {
                path = []
            }
        }
        Task {
            await store.beginCapture(reduceMotion: reduceMotion)
            await Task.yield()
            isRequestingCapture = false
        }
    }

    private func openProject(_ project: TaskProjectSelection) {
        guard isProjectWorkspace else { return }
        store.query = .unfinished
        store.projectSelection = project
    }
}

private struct TaskListSelection: Equatable {
    let external: Bool
    let location: TaskStore.NavigationLocation
}

struct TaskRowDismissalOverlay: View {
    let editing: TaskRowEditing?
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            if let editing, editing.isExpanded, editing.bounds != .zero {
                let origin = geometry.frame(in: .global).origin
                let height = max(0, min(geometry.size.height, editing.viewport.maxY - origin.y))
                TaskRowDismissal(bounds: editing.bounds.offsetBy(dx: -origin.x, dy: -origin.y),
                                 size: CGSize(width: geometry.size.width, height: height), close: close)
                    .allowsHitTesting(false)
            }
        }
        .background {
            GeometryReader { geometry in
                if let editing, editing.bounds != .zero {
                    let origin = geometry.frame(in: .global).origin
                    let bounds = editing.bounds.offsetBy(dx: -origin.x, dy: -origin.y)
                    let viewport = editing.viewport.offsetBy(dx: -origin.x, dy: -origin.y)
                    let bottom = editing.isTextInputActive ? geometry.size.height : viewport.maxY
                    let clip = CGRect(x: viewport.minX, y: viewport.minY, width: viewport.width, height: bottom - viewport.minY)
                    let card = TaskListRow.editorShape.path(in: bounds)
                    let tint = colorScheme == .dark ? Color.white : Color.black
                    Canvas { context, size in
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(tint.opacity(0.08)))
                        context.clip(to: Path(clip))
                        var shadow = context
                        shadow.addFilter(.shadow(color: .black.opacity(0.12), radius: 12, y: 3, options: .shadowOnly))
                        shadow.fill(card, with: .color(.black))
                        context.blendMode = .clear
                        context.fill(card, with: .color(.black))
                    }
                    .opacity(editing.revealProgress)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
