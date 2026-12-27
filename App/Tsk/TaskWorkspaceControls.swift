import Portal
import SwiftUI
import TskCore

extension EnvironmentValues {
    @Entry var workspaceKeyboardVisible = false
    @Entry var workspaceDaySheetPresented = false
}

struct TaskWorkspaceFooter: View {
    let paging: TaskDayPaging

    static let reservedHeight = TaskDayNavigator.compactHeight + 8

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .frame(height: Self.reservedHeight)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { paging.navigatorBounds = $0 }
    }
}

struct TaskDaySheetSuspended: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
}

@MainActor struct TaskWorkspaceControls {
    let workspace: Binding<WorkspaceView>?
    let capture: () -> Void

    static func menu(_ workspace: Binding<WorkspaceView>, projects: ProjectTree) -> some View {
        Menu {
            Button("Browse projects", systemImage: "folder") { workspace.wrappedValue = .projects }
            Section("Projects") {
                projectChoices(projects) { workspace.wrappedValue = .project($0) }
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .frame(width: TaskDayNavigator.rowHeight, height: TaskDayNavigator.rowHeight)
                .background(.quaternary, in: Circle())
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .menuIndicator(.hidden)
        .accessibilityLabel("Workspace menu")
        .accessibilityValue(workspace.wrappedValue == .today ? "Planner" : workspace.wrappedValue.title)
        .accessibilityIdentifier("workspace-menu")
    }

    @ViewBuilder static func projectChoices(_ projects: ProjectTree, titles: Namespace.ID? = nil, select: @escaping @MainActor (UTF8String?) -> Void) -> some View {
        Button { select(nil) } label: {
            if let titles {
                Text("No project").sharedElementSource(id: TaskProjectSelection.unassigned, in: titles)
            } else {
                Text("No project")
            }
        }
        projectRows(projects.active, titles: titles, select: select)
        if !projects.archived.isEmpty {
            Menu("Archived projects", systemImage: "archivebox") {
                projectRows(projects.archived, select: select)
            }
        }
    }

    private static func projectRows(_ projects: [ProjectTreeRow], titles: Namespace.ID? = nil, select: @escaping @MainActor (UTF8String?) -> Void) -> some View {
        ForEach(projects) { row in
            let name = row.name.isEmpty ? "." : row.name
            Button { select(row.path) } label: {
                if let titles {
                    Text(name)
                        .sharedElementSource(id: TaskProjectSelection.project(row.path.rawValue), in: titles)
                        .padding(.leading, CGFloat(row.depth) * 16)
                } else {
                    Text(String(repeating: " ", count: row.depth) + name)
                }
            }
            .disabled(!row.isProject)
            .accessibilityLabel(row.path.rawValue)
            .accessibilityIdentifier("project-" + row.path.rawValue)
        }
    }
}
