import SwiftUI
import TskCore

extension EnvironmentValues {
    @Entry var workspaceKeyboardVisible = false
}

struct TaskWorkspaceFooter: View {
    @Environment(\.workspaceKeyboardVisible) private var keyboardVisible
    let store: TaskStore
    let paging: TaskDayPaging
    let geometry: GeometryProxy
    let controls: TaskWorkspaceControls?
    var openPlannerDay: ((Date) -> Void)? = nil

    static let reservedHeight = TaskDayNavigator.compactHeight + 8

    var body: some View {
        let navigator = TaskDayNavigator(store: store, paging: paging,
                                         controls: controls, openPlannerDay: openPlannerDay)
        Group {
            if let editing = store.rowEditing, !editing.isTextInputActive, !keyboardVisible {
                navigator.bar(width: geometry.size.width, allowsDateNavigation: false)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.horizontal, 8)
            } else {
                Color.clear.allowsHitTesting(false)
            }
        }
        .frame(height: Self.reservedHeight)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { paging.navigatorBounds = $0 }
    }
}

struct TaskDaySheetSuspended: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

struct TaskWorkspaceControls {
    let workspace: Binding<WorkspaceView>?
    let capture: () -> Void

    static func menu(_ workspace: Binding<WorkspaceView>) -> some View {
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
        } label: {
            Image(systemName: "line.3.horizontal")
                .frame(width: TaskDayNavigator.rowHeight, height: TaskDayNavigator.rowHeight)
                .background(.quaternary, in: Circle())
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .accessibilityLabel("Workspace menu")
        .accessibilityValue(workspace.wrappedValue == .today ? "Planner" : workspace.wrappedValue.title)
        .accessibilityIdentifier("workspace-menu")
    }
}
