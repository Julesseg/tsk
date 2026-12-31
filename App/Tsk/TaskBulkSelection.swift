import Foundation
import SwiftUI
import UIKit
import TskCore

extension TaskStore {
    func toggleSelection(_ id: UUID) {
        guard !isSelectionPressActive, !isSaving else { return }
        if selectionPicker != nil { selectionPicker = nil; return }
        let generation = taskSelectionGeneration
        let context = completionContext
        Task {
            guard generation == taskSelectionGeneration,
                  await finishRowEditingForSelection(), generation == taskSelectionGeneration,
                  context == completionContext else { return }
            guard visibleTasks.contains(where: { $0.id == id && $0.canComplete }) else { return }
            if !selectedTaskIDs.insert(id).inserted { selectedTaskIDs.remove(id) }
        }
    }

    var selectionTasks: [TaskRecord] {
        let ids = selectedTaskIDs
        return allTasks.filter { ids.contains($0.id) }
    }

    func selectionDateIsModified(_ field: TaskDateField) -> Bool {
        guard selectionChanges[field] != nil else { return false }
        return (try? selectionChanges.modifies(field, tasks: selectionTasks)) ?? true
    }

    var hasSelectionChanges: Bool {
        guard selectionChanges != TaskSelectionChanges() else { return false }
        return (try? selectionChanges.modifies(tasks: selectionTasks)) ?? true
    }

    func resetSelectionDate(_ field: TaskDateField) {
        selectionChanges[field] = nil
        error = nil
    }

    func toggleSelectionCompletion() {
        guard !isSaving, !isSelectionGestureActive else { return }
        selectionChanges.complete.toggle()
        error = nil
    }

    func commitTaskSelection() async {
        guard !isSaving, !isSelectionGestureActive, hasSelectionChanges else { return }
        let ids = selectedTaskIDs
        let generation = taskSelectionGeneration
        let changes = selectionChanges
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await manager.applySelection(ids: Array(ids), changes: changes)
            if generation == taskSelectionGeneration {
                selectionChanges = TaskSelectionChanges()
                selectionPicker = nil
                if changes.complete { endTaskSelection() }
            }
            await reload()
        } catch { self.error = error.localizedDescription }
    }

    private func finishRowEditingForSelection() async -> Bool {
        rowEditing?.parameter = nil
        return await finishRowEditing(reduceMotion: UIAccessibility.isReduceMotionEnabled)
    }

    func finishRowEditing(reduceMotion: Bool) async -> Bool {
        guard let editing = rowEditing else { return true }
        return await editing.saveAndCollapse(in: self, reduceMotion: reduceMotion)
    }
}

struct TaskSelectionPicker<Control: View, Panel: View>: View {
    let store: TaskStore
    let picker: TaskStore.SelectionPicker
    @ViewBuilder let control: () -> Control
    @ViewBuilder let panel: () -> Panel
    @Namespace private var glass

    var body: some View {
        if store.selectionPicker == nil || store.selectionPicker == picker {
            GlassEffectContainer {
                if store.selectionPicker == picker {
                    panel()
                        .glassEffect(.regular, in: .rect(cornerRadius: 28))
                        .glassEffectID(picker, in: glass)
                        .glassEffectTransition(.matchedGeometry)
                } else {
                    control()
                        .glassEffectID(picker, in: glass)
                        .glassEffectTransition(.matchedGeometry)
                }
            }
        }
    }
}

struct TaskSelectionBar: View {
    let store: TaskStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let calendars: TaskSelectionCalendars

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let error = store.error {
                Text(error).font(.callout).foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
                    .accessibilityIdentifier("task-selection-error")
            }
            if store.selectionPicker == nil || store.selectionPicker == .tags {
                TaskSelectionOrganizationControls(store: store)
            }
            dateControl(.scheduled)
            dateControl(.deadline)
            if store.selectionPicker == nil {
                HStack(spacing: 12) {
                    applyButton
                    Spacer(minLength: 0)
                    completeButton
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 12).padding(.vertical, 4)
        .disabled(store.isSaving)
        .allowsHitTesting(!store.isSelectionGestureActive)
    }

    private func dateControl(_ field: TaskDateField) -> some View {
        TaskSelectionPicker(store: store, picker: .date(field)) {
            dateButton(field)
        } panel: {
            TaskSelectionDatePicker(store: store, field: field, calendars: calendars)
                .frame(maxWidth: 360)
        }
    }

    private func dateButton(_ field: TaskDateField) -> some View {
        let parameter: TaskRowParameter = field == .scheduled ? .scheduled : .deadline
        let modified = store.selectionDateIsModified(field)
        return HStack(spacing: 0) {
            if modified {
                Button { store.resetSelectionDate(field) } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .transition(.opacity)
                .accessibilityLabel("Reset " + parameter.title.lowercased())
                .accessibilityIdentifier("reset-selection-" + field.rawValue)
            }
            Button {
                store.error = nil
                store.selectionPicker = .date(field)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: parameter.symbol)
                    if modified, let change = store.selectionChanges[field] {
                        Text(dateValue(change)).transition(.opacity)
                    }
                }
                .padding(.horizontal, modified ? 16 : 0)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(field == .scheduled ? "Scheduled for selected tasks" : "Deadline for selected tasks")
            .accessibilityValue(modified ? "Modified" : "Unchanged")
            .accessibilityIdentifier("selection-" + field.rawValue)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .glassEffect(.regular.tint(modified ? Color.accentColor.opacity(0.15) : .clear).interactive(), in: Capsule())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: modified)
    }

    private func dateValue(_ change: TaskDateChange) -> String {
        switch change {
        case .remove: "None"
        case .day(let date): date.formatted(date: .abbreviated, time: .omitted)
        case .set(let date): date.formatted(date: .abbreviated, time: .shortened)
        case .exact(let intent): intent.date.formatted(date: .abbreviated, time: intent.hasTime ? .shortened : .omitted)
        }
    }

    private var applyButton: some View {
        let modified = store.hasSelectionChanges
        return Button { Task { await store.commitTaskSelection() } } label: {
            Text(modified ? "Apply to \(store.selectedTaskIDs.count)" : "\(store.selectedTaskIDs.count) selected")
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(store.selectedTaskIDs.count)))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .buttonStyle(TaskSelectionApplyStyle())
        .glassEffect(.regular.tint(modified ? Color.accentColor.opacity(0.15) : .clear).interactive(), in: Capsule())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: modified)
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: store.selectedTaskIDs.count)
        .disabled(!modified)
        .accessibilityIdentifier("task-selection-apply")
        #if DEBUG
        .accessibilityValue(store.selectionGestureProof)
        #endif
    }

    private var completeButton: some View {
        Button { store.toggleSelectionCompletion() } label: {
            Label("Complete selected tasks", systemImage: "checkmark")
                .labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .glassEffect(.regular.tint(store.selectionChanges.complete ? Color.accentColor.opacity(0.15) : .clear).interactive(), in: Circle())
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: store.selectionChanges.complete)
            .accessibilityValue(store.selectionChanges.complete ? "Modified" : "Unchanged")
            .accessibilityIdentifier("complete-task-selection")
    }
}

private struct TaskSelectionApplyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}
