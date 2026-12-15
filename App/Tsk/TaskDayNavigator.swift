import SwiftUI
import TskCore

struct TaskDayNavigator: View {
    let store: TaskStore
    let paging: TaskDayPaging
    let controls: TaskWorkspaceControls
    var openPlannerDay: ((Date) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var windowBottomInset: CGFloat = 0
    @State private var calendarHeight: CGFloat = 340
    @State private var calendarSession = UUID()

    static let rowHeight: CGFloat = 44
    static let compactHeight: CGFloat = 64
    private var compact: PresentationDetent { .height(Self.compactHeight) }
    // The native expanded detent adds the window’s bottom inset to its requested height.
    private var expanded: PresentationDetent { .height(Self.compactHeight + calendarHeight - windowBottomInset) }

    private var calendar: Calendar { .autoupdatingCurrent }
    private var isEditing: Bool { store.rowEditing != nil }
    private var canChooseDate: Bool { !store.isSelectionPressActive && !store.isSelectionGestureActive && !isEditing && !store.isSaving }
    private var canPage: Bool { store.isDayPage && !store.isSelectingTasks && store.taskDrag == nil && !paging.isCalendarVisible }
    private var today: Date { calendar.startOfDay(for: store.currentDate) }
    private var canReturnToToday: Bool {
        canChooseDate && !store.isSelectingTasks && store.taskDrag == nil && (!store.isDayPage || store.displayedDay != today)
    }
    private var isScheduling: Bool { !store.selectedTaskIDs.isEmpty }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    bar(width: geometry.size.width)
                    TaskDayMonthCalendar(store: store, width: geometry.size.width - 32,
                                         canChooseDate: canChooseDate, choose: chooseDate)
                        .id(calendarSession)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { calendarHeight = $0 }
                        .accessibilityHidden(!paging.isCalendarVisible || geometry.size.height <= Self.compactHeight)
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(!paging.isCalendarVisible)
            .accessibilityIdentifier("planner-sheet-content")
        }
        .presentationDetents(isEditing ? [compact] : [compact, expanded], selection: Binding(
            get: { !isEditing && paging.isCalendarVisible ? expanded : compact },
            set: { detent in
                if detent == expanded || detent == compact { paging.isCalendarVisible = !isEditing && detent == expanded }
            }
        ))
        .presentationDragIndicator(.hidden)
        .presentationContentInteraction(.resizes)
        .presentationBackgroundInteraction(.enabled(upThrough: compact))
        .interactiveDismissDisabled()
        .onChange(of: isEditing, initial: true) { _, editing in
            if editing && paging.isCalendarVisible { closeCalendar() }
        }
        .onChange(of: paging.isCalendarVisible) { _, visible in
            if !visible { calendarSession = UUID() }
        }
        .onChange(of: store.completionContext) { _, _ in closeCalendar() }
    }

    private func bar(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            if let workspace = controls.workspace {
                TaskWorkspaceControls.menu(workspace, projects: store.workspaceProjects)
            } else {
                Color.clear.frame(width: Self.rowHeight)
            }
            dateLabel
                .accessibilityHidden(!isEditing)
                .frame(maxWidth: .infinity)
                .overlay {
                    if !isEditing {
                        TaskDayPillInput(day: store.isDayPage ? store.displayedDay : nil, hint: pillHint,
                                         windowBottomInset: $windowBottomInset, canReturnToToday: canReturnToToday,
                                         activate: toggleCalendar, returnToToday: returnToToday) { distance, velocity, state in
                            pan(distance: distance, velocity: velocity, state: state, width: width)
                        }
                    }
                }
            Button(action: controls.capture) {
                Image(systemName: "plus").frame(width: Self.rowHeight, height: Self.rowHeight)
                    .background(.quaternary, in: Circle())
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("New task")
            .accessibilityIdentifier("new-task")
        }
        .font(.title2)
        .buttonStyle(.plain)
        .frame(height: Self.rowHeight)
        .padding(.horizontal, (Self.compactHeight - Self.rowHeight) / 2)
        .frame(height: Self.compactHeight)
    }

    private var dateLabel: some View {
        Group {
            if store.isDayPage {
                dayLabel
            } else {
                TaskDateDash()
            }
        }
        .font(.title3.weight(.semibold))
        .lineLimit(1)
        .frame(height: Self.rowHeight)
    }

    private var dayLabel: some View {
        TaskDayLabelPages(offset: paging.offset) {
            dayText(store.displayedDay)
            ForEach([paging.trailingPreview, paging.preview].compactMap { $0 }, id: \.day) { preview in
                dayText(preview.day)
                    .layoutValue(key: TaskDayLabelSide.self, value: preview.side)
                    .transition(.identity)
            }
        }
        .clipped()
    }

    private func dayText(_ day: Date) -> some View {
        Text(day, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
            .monospacedDigit()
            .minimumScaleFactor(0.8)
    }

    private var pillHint: String {
        if paging.isCalendarVisible { return "Tap or swipe down to collapse the calendar." }
        if isScheduling { return "Tap to schedule selected tasks" }
        let browse = store.isDayPage ? "Swipe left or right to browse days. " : ""
        let hold = canReturnToToday ? " Hold to go to Today." : ""
        return browse + "Swipe up or tap to open the month calendar." + hold
    }

    private func pan(distance: CGPoint, velocity: CGPoint, state: UIGestureRecognizer.State, width: CGFloat) {
        guard canPage && canChooseDate else { return }
        switch state {
        case .began, .changed:
            paging.drag(distance: distance.x, width: width, store: store)
        case .ended, .cancelled, .failed:
            paging.settle(distance: distance.x, velocity: velocity.x, width: width, store: store,
                          reduceMotion: reduceMotion, cancelled: state != .ended)
        default: break
        }
    }

    private func toggleCalendar() {
        guard canChooseDate else { return }
        withAnimation { paging.isCalendarVisible.toggle() }
    }

    private func closeCalendar() {
        withAnimation { paging.isCalendarVisible = false }
    }

    private func returnToToday() {
        closeCalendar()
        navigate(to: today)
    }

    private func chooseDate(_ date: Date) {
        guard canChooseDate else { return }
        if store.isSelectingTasks {
            guard date >= today else { return }
            Task {
                await store.scheduleSelection(on: date) { closeCalendar() }
            }
        } else {
            closeCalendar()
            navigate(to: date)
        }
    }

    private func navigate(to day: Date) {
        if store.isDayPage {
            paging.navigate(to: day, store: store, reduceMotion: reduceMotion)
        } else if let openPlannerDay {
            openPlannerDay(day)
        } else {
            store.browseDay(day)
        }
    }
}

struct TaskDayPillInput: UIViewRepresentable {
    let day: Date?
    let hint: String
    @Binding var windowBottomInset: CGFloat
    let canReturnToToday: Bool
    let activate: () -> Void
    let returnToToday: () -> Void
    let pan: (CGPoint, CGPoint, UIGestureRecognizer.State) -> Void

    func makeUIView(context: Context) -> Input { Input() }

    func updateUIView(_ input: Input, context: Context) {
        input.actions = self
        input.hold.isEnabled = canReturnToToday
        input.accessibilityValue = day.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
        input.accessibilityHint = hint
        input.accessibilityCustomActions = canReturnToToday ? [input.todayAction] : nil
    }

    class Pan: UIPanGestureRecognizer {
        private var touchOrigin = CGPoint.zero
        var didEnd: ((CGPoint, CGPoint) -> Void)?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if numberOfTouches == 0, let touch = touches.first {
                touchOrigin = touch.location(in: view?.window)
            }
            super.touchesBegan(touches, with: event)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            let point = touches.first?.location(in: view?.window)
            super.touchesEnded(touches, with: event)
            // UIKit can coalesce the target callbacks for a fast swipe.
            if state == .ended, let point {
                didEnd?(distance(to: point), velocity(in: view?.window))
            }
        }

        func distance(to point: CGPoint) -> CGPoint {
            CGPoint(x: point.x - touchOrigin.x, y: point.y - touchOrigin.y)
        }
    }

    final class Input: UIView, UIGestureRecognizerDelegate {
        var actions: TaskDayPillInput?
        let hold = UILongPressGestureRecognizer()
        lazy var todayAction = UIAccessibilityCustomAction(name: "Go to Today") { [weak self] _ in
            guard let actions = self?.actions, actions.canReturnToToday else { return false }
            actions.returnToToday()
            return true
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityIdentifier = "planner-date-pill"
            accessibilityLabel = "Browse date"
            accessibilityTraits = .button
            let pan = Pan(target: self, action: #selector(panned))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            pan.didEnd = { [weak self] distance, velocity in self?.actions?.pan(distance, velocity, .ended) }
            hold.addTarget(self, action: #selector(held))
            hold.allowableMovement = 8
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.require(toFail: pan)
            tap.require(toFail: hold)
            for recognizer in [pan, hold, tap] { addGestureRecognizer(recognizer) }
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let inset = window?.safeAreaInsets.bottom, let actions, actions.windowBottomInset != inset {
                actions.windowBottomInset = inset
            }
        }

        override func accessibilityActivate() -> Bool { tapped(); return true }
        @objc private func tapped() { actions?.activate() }
        @objc private func held() { if hold.state == .began { actions?.returnToToday() } }

        @objc private func panned(_ recognizer: Pan) {
            guard recognizer.state != .ended else { return }
            actions?.pan(recognizer.distance(to: recognizer.location(in: window)), recognizer.velocity(in: window), recognizer.state)
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? Pan else { return true }
            let speed = pan.velocity(in: window)
            return abs(speed.x) > abs(speed.y)
        }
    }
}

private struct TaskDayMonthCalendar: View {
    let store: TaskStore
    let width: CGFloat
    let canChooseDate: Bool
    let choose: (Date) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private struct CalendarInput: Equatable {
        let month: Date
        let today: Date
        let tasks: [TaskRecord]
    }

    @State private var taskDays: Set<Date> = []
    @State private var grid = TaskDayMonthGrid.Cache()
    @State private var browsedMonth: Date?
    @State private var offset: CGFloat = 0
    @State private var settling: UUID?

    private var calendar: Calendar { .autoupdatingCurrent }
    private var month: Date { browsedMonth ?? calendar.dateInterval(of: .month, for: store.displayedDay)?.start ?? store.displayedDay }

    var body: some View {
        let activeMonth = month
        let previous = calendar.date(byAdding: .month, value: -1, to: activeMonth)
        let next = calendar.date(byAdding: .month, value: 1, to: activeMonth)
        let months = [previous, activeMonth, next].compactMap { $0 }
        let pages = Array(zip(months, grid.views(for: months)))
        let input = CalendarInput(month: activeMonth, today: calendar.startOfDay(for: store.currentDate), tasks: store.allTasks)
        let isScheduling = store.isSelectingTasks
        return VStack(spacing: 4) {
            if isScheduling {
                Text("Schedule \(store.selectedTaskIDs.count) selected").font(.subheadline.weight(.semibold))
            }
            TaskMonthPages(activeIndex: previous == nil ? 0 : 1, offset: offset) {
                ForEach(pages, id: \.0) { date, view in
                    let active = date == activeMonth
                    let side: CGFloat = active ? 0 : date < activeMonth ? -1 : 1
                    VStack(spacing: 4) {
                        Text(date, format: .dateTime.month(.wide).year()).font(.headline)
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .padding(.horizontal, 44)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .mask {
                                Rectangle().frame(width: max(0, width - 88))
                                    .offset(x: -width * (side + offset))
                            }
                            .gesture(TaskMonthSwipe(update: handleMonthPan))
                        TaskDayMonthGrid(grid: view, month: date, selected: store.displayedDay,
                                         taskDays: taskDays, minimum: isScheduling ? input.today : nil,
                                         expanded: active, choose: choose, swipe: handleMonthPan)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(active && settling == nil)
                    .accessibilityHidden(!active)
                    .transition(.identity)
                }
            }
            .clipped()
            .overlay(alignment: .top) {
                HStack {
                    Button("Previous month", systemImage: "chevron.left") { settle(-1) }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    Spacer()
                    Button("Next month", systemImage: "chevron.right") { settle(1) }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                .disabled(settling != nil)
            }
            if isScheduling, let error = store.error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("task-selection-error")
            }
            if store.isSaving { ProgressView("Saving selected tasks") }
        }
        .contentShape(Rectangle())
        .disabled(!canChooseDate)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("planner-month-calendar")
        .task(id: input) {
            guard let end = calendar.dateInterval(of: .month, for: next ?? activeMonth)?.end else { return }
            let interval = DateInterval(start: previous ?? activeMonth, end: end)
            let days = await store.manager.taskDays(in: interval, records: input.tasks)
            if !Task.isCancelled { taskDays = days }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    private func handleMonthPan(distance: CGFloat, velocity: CGFloat, phase: UIGestureRecognizer.State) {
        guard canChooseDate, settling == nil else { return }
        switch phase {
        case .began, .changed:
            offset = min(1, max(-1, distance / max(1, width)))
        case .ended:
            let threshold = max(42, width * 0.24)
            let travel = abs(distance) >= threshold ? distance : distance + velocity * 0.12
            settle(abs(distance) >= 20 && abs(travel) >= threshold ? (travel < 0 ? 1 : -1) : 0)
        case .cancelled, .failed:
            settle(0)
        default: break
        }
    }

    private func settle(_ step: Int) {
        guard settling == nil else { return }
        let destination = calendar.date(byAdding: .month, value: step, to: month) ?? month
        let target = destination == month ? 0 : -CGFloat(step)
        let id = UUID()
        settling = id
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22), completionCriteria: .removed) {
            offset = target
        } completion: {
            guard settling == id else { return }
            withAnimation(nil) {
                browsedMonth = destination
                offset = 0
                settling = nil
            }
        }
    }
}

private struct TaskMonthPages: Layout {
    let activeIndex: Int
    var offset: CGFloat

    var animatableData: CGFloat {
        get { offset }
        set { offset = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        let pageProposal = ProposedViewSize(width: width, height: nil)
        return CGSize(width: width, height: subviews[activeIndex].sizeThatFits(pageProposal).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() {
            let x = bounds.minX + (CGFloat(index - activeIndex) + offset) * bounds.width
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

final class TaskMonthPan: TaskDayPillInput.Pan, UIGestureRecognizerDelegate {
    var update: ((CGFloat, CGFloat, UIGestureRecognizer.State) -> Void)?

    init() {
        super.init(target: nil, action: nil)
        maximumNumberOfTouches = 1
        delegate = self
        addTarget(self, action: #selector(moved))
        didEnd = { [weak self] distance, velocity in self?.update?(distance.x, velocity.x, .ended) }
    }

    @objc private func moved() {
        guard state != .ended else { return }
        update?(distance(to: location(in: view?.window)).x, velocity(in: view?.window).x, state)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let travel = distance(to: location(in: view?.window))
        return abs(travel.x) > abs(travel.y) * 1.5
    }
}

private struct TaskMonthSwipe: UIGestureRecognizerRepresentable {
    let update: (CGFloat, CGFloat, UIGestureRecognizer.State) -> Void

    func makeUIGestureRecognizer(context: Context) -> TaskMonthPan { TaskMonthPan() }

    func updateUIGestureRecognizer(_ pan: TaskMonthPan, context: Context) { pan.update = update }

    func handleUIGestureRecognizerAction(_ pan: TaskMonthPan, context: Context) {}
}

private struct TaskDayLabelSide: LayoutValueKey {
    static let defaultValue: CGFloat = 0
}

private struct TaskDayLabelPages: Layout {
    var offset: CGFloat

    var animatableData: CGFloat {
        get { offset }
        set { offset = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let current = subviews[0].sizeThatFits(.unspecified)
        let side: CGFloat = offset < 0 ? 1 : -1
        var width = current.width
        if offset != 0, let adjacent = subviews.dropFirst().first(where: { $0[TaskDayLabelSide.self] == side }) {
            width += (adjacent.sizeThatFits(.unspecified).width - width) * min(1, abs(offset))
        }
        return CGSize(width: min(width, proposal.width ?? width), height: current.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let labelProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        for label in subviews {
            let x = bounds.midX + (label[TaskDayLabelSide.self] + offset) * bounds.width
            label.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: labelProposal)
        }
    }
}

private struct TaskDateDash: View {
    var body: some View {
        Image(systemName: "minus").font(.title2.bold())
    }
}

struct TaskPlannerLeadingDate: View {
    let task: TaskRecord
    let day: Date?
    let today: Date

    @ScaledMetric(relativeTo: .caption2) private var dateSize: CGFloat = 9

    var body: some View {
        let calendar = Calendar.autoupdatingCurrent
        let scheduled = task.scheduled(calendar: calendar)
        let showsDate = scheduled.map { date in
            day.map { !calendar.isDate($0, inSameDayAs: date.date) } ?? true
        } ?? false
        let isCarried = task.status == "pending" && day == calendar.startOfDay(for: today)
            && scheduled.map { $0.hasTime && $0.date < calendar.startOfDay(for: today) } == true
        VStack(spacing: 1) {
            if let scheduled, showsDate {
                Text(scheduled.date, format: .dateTime.month(.abbreviated).day())
                    .font(.system(size: scheduled.hasTime ? dateSize : dateSize + 2, weight: scheduled.hasTime ? .regular : .semibold))
            }
            if let scheduled, scheduled.hasTime {
                Text(scheduled.date, style: .time)
                    .font(.caption.bold().monospacedDigit())
            } else if !showsDate {
                TaskDateDash()
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(isCarried ? Color.red : Color.secondary)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scheduled.map {
            "Scheduled " + $0.date.formatted(date: .abbreviated, time: $0.hasTime ? .shortened : .omitted)
        } ?? "Unscheduled")
        .accessibilityIdentifier("planner-leading-\(task.id.uuidString)")
    }
}

struct TaskDaySheetExit: UIViewControllerRepresentable {
    let reduceMotion: Bool
    let completion: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.reduceMotion = reduceMotion
        controller.completion = completion
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.cancelExit?()
    }

    final class Controller: UIViewController {
        var reduceMotion = false
        var completion: (() -> Void)?
        var cancelExit: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            let container = sequence(first: self, next: \.parent)
                .compactMap { $0.presentationController?.containerView }
                .first { view.isDescendant(of: $0) }
            guard !reduceMotion, let window = view.window, let container else {
                completion?()
                return
            }
            let top = view.convert(view.bounds, to: window).minY
            let distance = window.bounds.maxY - top + window.safeAreaInsets.bottom
            let original = container.transform
            let animator = UIViewPropertyAnimator(duration: 0.28, curve: .easeInOut) {
                container.transform = original.translatedBy(x: 0, y: distance)
            }
            cancelExit = {
                animator.stopAnimation(true)
                container.transform = original
            }
            animator.addCompletion { [weak self] _ in
                self?.cancelExit = nil
                self?.completion?()
            }
            animator.startAnimation()
        }
    }
}
