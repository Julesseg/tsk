import SwiftUI
import TskNative

struct TaskStorageRootView: View {
    @State private var automation = TaskURLController { await UIApplication.shared.open($0) }
    @State private var store: TaskStore?
    @State private var error: String?

    var body: some View {
        Group {
            if let store {
                ContentView(store: store)
            } else if let error {
                ContentUnavailableView {
                    Label("Tasks unavailable", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Retry") { Task { await open() } }
                }
                .accessibilityIdentifier("shared-storage-error")
            } else {
                ProgressView("Opening saved tasks…")
            }
        }
        .task { await open() }
        .onOpenURL { url in
            Task {
                await automation.receive(url, store: store)
                if store == nil, let error { await automation.storageUnavailable(SharedStorageError.initialization(error)) }
            }
        }
        .onChange(of: store == nil) { _, missing in
            if !missing, let store { Task { await automation.executePending(in: store) } }
        }
        .modifier(TaskActionMessage(controller: automation, isActive: automation.findResults == nil && store?.presentedTaskPanels.isEmpty != false && store?.rowEditing?.parameter == nil))
        .sheet(item: $automation.findResults) { results in
            if let store { TaskFindResultsView(results: results, store: store)
                    .modifier(TaskActionMessage(controller: automation, isActive: store.presentedTaskPanels.isEmpty)) }
        }
        .environment(automation)
    }

    private func open() async {
        do {
            #if DEBUG
            try await installRecordedRecurrenceFixture()
            try await runTaskAutomationFixture()
            #endif
            let opened = try TaskStore()
            store = opened
            error = nil
        } catch {
            ForegroundTaskNavigation.shared.connect { _ in throw error }
            self.error = error.localizedDescription
            await automation.storageUnavailable(error)
        }
    }
}
