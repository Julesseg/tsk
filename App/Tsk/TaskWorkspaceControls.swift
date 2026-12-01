import SwiftUI
import TskCore

struct TaskWorkspaceFooter: View {
    let store: TaskStore
    let paging: TaskDayPaging
    let geometry: GeometryProxy
    let controls: TaskWorkspaceControls?
    var openPlannerDay: ((Date) -> Void)? = nil
    @State private var pull: CGFloat = 0

    struct Metrics {
        let width: CGFloat
        let availableHeight: CGFloat
        let bottomInset: CGFloat

        init(_ geometry: GeometryProxy) {
            width = min(geometry.size.width, 440)
            availableHeight = geometry.size.height
            bottomInset = geometry.safeAreaInsets.bottom
        }

        var diameter: CGFloat { max(44, width * 0.122) }
        var margin: CGFloat { width / 14 }
        var gap: CGFloat { width / 30 }
        var pillWidth: CGFloat { max(diameter, width - 2 * (margin + diameter + gap)) }
        var bottomPadding: CGFloat { margin - bottomInset }
        var footerHeight: CGFloat { diameter + bottomPadding + 8 }
    }

    var body: some View {
        let metrics = Metrics(geometry)
        ZStack(alignment: .bottom) {
            TaskDayNavigator(store: store, paging: paging, availableWidth: geometry.size.width,
                             metrics: metrics, pull: $pull, openPlannerDay: openPlannerDay)
                .zIndex(pull > 0 ? 1 : 0)
            if let controls {
                controls.buttons(diameter: metrics.diameter, interactive: pull == 0 && !paging.isCalendarVisible)
                    .padding(.horizontal, metrics.margin)
                    .frame(width: metrics.width)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: metrics.diameter, alignment: .bottom)
        .padding(.top, 8)
        .padding(.bottom, metrics.bottomPadding)
    }
}

struct TaskWorkspaceControls {
    let workspace: Binding<WorkspaceView>?
    let capture: () -> Void

    func buttons(diameter: CGFloat, interactive: Bool) -> some View {
        HStack {
            if let workspace {
                circle("line.3.horizontal", diameter: diameter) {
                    if interactive {
                        Menu {
                            Picker("Workspace", selection: workspace) {
                                Label("Planner", systemImage: "calendar").tag(WorkspaceView.today)
                                    .accessibilityIdentifier("open-today")
                                Label("Inbox", systemImage: "tray").tag(WorkspaceView.inbox)
                                    .accessibilityIdentifier("open-inbox")
                                Label("Projects", systemImage: "folder").tag(WorkspaceView.projects)
                                    .accessibilityIdentifier("open-projects")
                            }
                            .pickerStyle(.inline)
                        } label: { Color.clear.contentShape(Circle()) }
                        .menuIndicator(.hidden)
                        .accessibilityLabel("Workspace menu")
                        .accessibilityValue(workspace.wrappedValue == .today ? "Planner" : workspace.wrappedValue.title)
                        .accessibilityIdentifier("workspace-menu")
                    }
                }
            }
            Spacer()
            circle("plus", diameter: diameter) {
                if interactive {
                    Button(action: capture) { Color.clear.contentShape(Circle()) }
                        .accessibilityLabel("New task")
                        .accessibilityIdentifier("new-task")
                }
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(interactive)
    }

    private func circle(_ symbol: String, diameter: CGFloat, @ViewBuilder control: () -> some View) -> some View {
        Image(systemName: symbol)
            .font(.title2)
            .accessibilityHidden(true)
            .frame(width: diameter, height: diameter)
            .overlay(content: control)
            .glassEffect(.regular.interactive(), in: Circle())
    }
}
