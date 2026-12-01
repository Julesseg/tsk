import SwiftUI
import TskCore

struct TaskDayNavigator: View {
    let store: TaskStore
    let paging: TaskDayPaging
    let controls: TaskWorkspaceControls?
    var openPlannerDay: ((Date) -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var calendarHeight: CGFloat = 340
    @State private var calendarSession = UUID()

    static let rowHeight: CGFloat = 44
    static let compactHeight: CGFloat = 64
    private var compact: PresentationDetent { .height(Self.compactHeight) }
    private var expanded: PresentationDetent { .height(Self.compactHeight + calendarHeight) }

    private var calendar: Calendar { .autoupdatingCurrent }
    private var canChooseDate: Bool { !store.isSelectionPressActive && !store.isSelectionGestureActive && store.rowEditing == nil && !store.isSaving }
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
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(!paging.isCalendarVisible)
            .accessibilityIdentifier("planner-sheet-content")
        }
        .presentationDetents([compact, expanded], selection: Binding(
            get: { paging.isCalendarVisible ? expanded : compact },
            set: { detent in
                if detent == expanded || detent == compact { paging.isCalendarVisible = detent == expanded }
            }
        ))
        .presentationDragIndicator(.hidden)
        .presentationContentInteraction(.resizes)
        .presentationBackgroundInteraction(.enabled(upThrough: compact))
        .interactiveDismissDisabled()
        .onChange(of: paging.isCalendarVisible) { _, visible in
            if !visible { calendarSession = UUID() }
        }
        .onChange(of: store.completionContext) { _, _ in closeCalendar() }
    }

    func bar(width: CGFloat, allowsDateNavigation: Bool = true) -> some View {
        HStack(spacing: 8) {
            if let workspace = controls?.workspace {
                TaskWorkspaceControls.menu(workspace)
            } else {
                Color.clear.frame(width: Self.rowHeight)
            }
            dateLabel
                .accessibilityHidden(allowsDateNavigation)
                .frame(maxWidth: .infinity)
                .background(.quaternary, in: Capsule())
                .overlay {
                    if allowsDateNavigation {
                        TaskDayPillInput(day: store.isDayPage ? store.displayedDay : nil, hint: pillHint,
                                         canReturnToToday: canReturnToToday, activate: toggleCalendar,
                                         returnToToday: returnToToday) { distance, velocity, state in
                            pan(distance: distance, velocity: velocity, state: state, width: width)
                        }
                    }
                }
            if let controls {
                Button(action: controls.capture) {
                    Image(systemName: "plus").frame(width: Self.rowHeight, height: Self.rowHeight)
                        .background(.quaternary, in: Circle())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("New task")
                .accessibilityIdentifier("new-task")
            } else {
                Color.clear.frame(width: Self.rowHeight)
            }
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
                HStack(spacing: 7) {
                    Image(systemName: "chevron.left").font(.caption2.weight(.semibold))
                    dayLabel
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, 16)
            } else {
                TaskDateDash()
            }
        }
        .font(.subheadline.weight(.semibold))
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

private struct TaskDayPillInput: UIViewRepresentable {
    let day: Date?
    let hint: String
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

    final class Pan: UIPanGestureRecognizer {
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
                        TaskDayMonthGrid(grid: view, month: date, selected: store.displayedDay,
                                         minimum: isScheduling ? calendar.startOfDay(for: store.currentDate) : nil,
                                         expanded: active, choose: choose)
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
        .gesture(TaskMonthSwipe(enabled: canChooseDate) { distance, velocity, phase in
            pan(distance: distance, velocity: velocity, phase: phase, width: width)
        })
        .disabled(!canChooseDate)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("planner-month-calendar")
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private func pan(distance: CGFloat, velocity: CGFloat, phase: UIGestureRecognizer.State, width: CGFloat) {
        guard settling == nil else { return }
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
        let current = subviews[activeIndex].sizeThatFits(pageProposal).height
        let neighbor = activeIndex + (offset < 0 ? 1 : -1)
        var height = current
        if offset != 0, subviews.indices.contains(neighbor) {
            let adjacent = subviews[neighbor].sizeThatFits(pageProposal).height
            height += (adjacent - current) * min(1, abs(offset))
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() {
            let x = bounds.minX + (CGFloat(index - activeIndex) + offset) * bounds.width
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

private struct TaskMonthSwipe: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let update: (CGFloat, CGFloat, UIGestureRecognizer.State) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Direction { Direction() }

    func makeUIGestureRecognizer(context: Context) -> TaskDayPillInput.Pan {
        let pan = TaskDayPillInput.Pan()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func updateUIGestureRecognizer(_ pan: TaskDayPillInput.Pan, context: Context) {
        pan.isEnabled = enabled
        pan.didEnd = { distance, velocity in update(distance.x, velocity.x, .ended) }
    }

    func handleUIGestureRecognizerAction(_ pan: TaskDayPillInput.Pan, context: Context) {
        guard pan.state != .ended else { return }
        let distance = pan.distance(to: pan.location(in: pan.view?.window))
        update(distance.x, pan.velocity(in: pan.view?.window).x, pan.state)
    }

    final class Direction: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? TaskDayPillInput.Pan else { return false }
            let distance = pan.distance(to: pan.location(in: pan.view?.window))
            return abs(distance.x) > abs(distance.y) * 1.5
        }
    }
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
