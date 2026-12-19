import Foundation
import Observation
import SwiftUI
import TskCore

@MainActor @Observable
final class TaskRowEditing {
    let isCapture: Bool
    let rowID: String
    let context: TaskCompletionFeedback.Context
    private(set) var tasks: [TaskRecord]
    let ghosts: [TaskGhostOccurrence]
    private(set) var referenceDate: Date
    var draft: TaskRowDraft
    var parameter: TaskRowParameter?
    var savedTask: TaskRecord?
    var error: String?
    private(set) var scopeChoice: CheckedContinuation<Bool?, Never>?
    var isExpanded = false
    var isTextInputActive = false
    var isSaving = false
    var viewport = CGRect.zero
    private(set) var bounds = CGRect.zero
    private(set) var visibilityBounds = CGRect.zero
    private(set) var isAnimating = false
    var revealProgress: CGFloat = 0
    var focusInset: CGFloat = 12
    @ObservationIgnored private var motion: TaskRowMotion?

    init(draft: TaskRowDraft, rowID: String, context: TaskCompletionFeedback.Context, tasks: [TaskRecord], ghosts: [TaskGhostOccurrence], now: Date) {
        isCapture = false
        self.rowID = rowID
        self.context = context
        self.tasks = tasks
        self.ghosts = ghosts
        referenceDate = now
        self.draft = draft
    }

    init(capturing draft: TaskRowDraft, context: TaskCompletionFeedback.Context, tasks: [TaskRecord], ghosts: [TaskGhostOccurrence], now: Date) {
        isCapture = true
        isTextInputActive = true
        focusInset = 0
        self.draft = draft
        rowID = "capture-" + draft.original.id.uuidString
        self.context = context
        self.tasks = tasks
        self.ghosts = ghosts
        referenceDate = now
    }

    func setExpanded(_ expanded: Bool, reduceMotion: Bool) async {
        motion?.cancel()
        motion = nil
        isAnimating = true
        isExpanded = expanded
        let target: CGFloat = expanded ? 1 : 0
        let initial = revealProgress
        let duration = (expanded ? 0.18 : 0.14) * Double(abs(target - initial))
        guard !reduceMotion, duration > 0 else {
            revealProgress = target
            visibilityBounds = bounds
            isAnimating = false
            return
        }
        let animation = TaskRowMotion(duration: duration) { [weak self] eased in
            guard let self else { return }
            withTransaction(Transaction(animation: nil)) {
                revealProgress = initial + (target - initial) * eased
            }
        }
        motion = animation
        await animation.run()
        if motion === animation {
            revealProgress = target
            motion = nil
            visibilityBounds = bounds
            isAnimating = false
        }
    }

    func measure(_ bounds: CGRect) {
        self.bounds = bounds
        if !isAnimating { visibilityBounds = bounds }
    }

    func chooseScope(includingFollowingOccurrences: Bool?) {
        let choice = scopeChoice
        scopeChoice = nil
        choice?.resume(returning: includingFollowingOccurrences)
    }

    func collapse(in store: TaskStore, reduceMotion: Bool) async {
        parameter = nil
        await setExpanded(false, reduceMotion: reduceMotion)
        if store.rowEditing === self { store.rowEditing = nil }
    }

    func saveAndCollapse(in store: TaskStore, reduceMotion: Bool, includingParameter: Bool = false) async -> Bool {
        await save(in: store, reduceMotion: reduceMotion, includingParameter: includingParameter, continueCapture: false)
    }

    func submitCapture(_ draftID: UUID, in store: TaskStore, reduceMotion: Bool) async -> Bool {
        guard isCapture, draft.original.id == draftID else { return false }
        return await save(in: store, reduceMotion: reduceMotion, includingParameter: false, continueCapture: true)
    }

    private func save(in store: TaskStore, reduceMotion: Bool, includingParameter: Bool, continueCapture: Bool) async -> Bool {
        guard store.rowEditing === self, !isSaving, !store.isSaving, isExpanded else { return false }
        if parameter != nil && !includingParameter { parameter = nil; return false }
        if !isCapture, !draft.canEdit || (try? draft.hasChanges) == false {
            if let error, store.error == error { store.error = nil }
            await collapse(in: store, reduceMotion: reduceMotion)
            return true
        }
        isSaving = true
        defer { isSaving = false }
        let submittedTitle = draft.taskDraft.description
        do {
            if isCapture, submittedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await collapse(in: store, reduceMotion: reduceMotion)
                return true
            }
            let action: @Sendable (TaskManager) async throws -> TaskRecord
            if isCapture {
                let creation = try draft.creationDraft(at: store.currentDate)
                action = { try await $0.create(creation) }
            } else {
                let following: Bool
                if draft.original.isOccurrence, try draft.hasSeriesChanges,
                   let parent = draft.original.recurrenceInspection?.parentID,
                   store.allTasks.contains(where: { $0.id == parent && $0.status == "recurring" }) {
                    guard let choice = await withCheckedContinuation({ scopeChoice = $0 }) else { return false }
                    guard store.rowEditing === self else { return false }
                    following = choice
                } else {
                    following = false
                }
                action = { [draft] in try await $0.updateRow(draft, includingFollowingOccurrences: following) }
            }
            let saved = await store.perform(whileReloading: { saved in
                parameter = nil
                guard !continueCapture else { return }
                if draft.ghost == nil { savedTask = saved }
                await setExpanded(false, reduceMotion: reduceMotion)
            }, action)
            guard let saved else {
                error = store.error
                return false
            }
            if continueCapture {
                let currentTitle = draft.taskDraft.description
                draft = store.makeCaptureDraft()
                draft.taskDraft.description = currentTitle.hasPrefix(submittedTitle)
                    ? String(currentTitle.dropFirst(submittedTitle.count)) : currentTitle
                tasks = store.currentViewTasks
                referenceDate = store.currentDate
                error = nil
            } else if store.rowEditing === self {
                store.rowEditing = nil
            }
            if isCapture, !store.tasks.contains(where: { $0.id == saved.id }) {
                store.confirmCapture(saved)
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}

enum TaskRowParameter: String, Identifiable, CaseIterable {
    case project, tags, priority, scheduled, deadline, repeatFrequency = "repeat"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .project: "Project"
        case .tags: "Tags"
        case .scheduled: "Scheduled"
        case .deadline: "Deadline"
        case .priority: "Priority"
        case .repeatFrequency: "Repeat frequency"
        }
    }
    var attribute: String {
        switch self { case .deadline: "due"; default: rawValue }
    }
    var symbol: String {
        switch self {
        case .project: "folder"
        case .tags: "tag"
        case .scheduled: "calendar"
        case .deadline: "flag"
        case .priority: "exclamationmark"
        case .repeatFrequency: "repeat"
        }
    }
    func date(in draft: TaskDraft) -> Date? {
        switch self {
        case .scheduled: draft.plannedDate
        case .deadline: draft.deadline
        default: nil
        }
    }
    func value(in draft: TaskDraft) -> String? {
        if self == .tags { return draft.tags.isEmpty ? nil : draft.tags.joined(separator: ", ") }
        if let date = date(in: draft) {
            let hasTime = switch self {
            case .scheduled: draft.scheduled()?.hasTime == true
            case .deadline: draft.dateIntent(for: .deadline)?.hasTime == true
            default: true
            }
            return date.formatted(date: .abbreviated, time: hasTime ? .shortened : .omitted)
        }
        guard let raw = draft.attributes[attribute], !raw.isEmpty else { return nil }
        switch self {
        case .project: return raw
        case .priority: return Self.priorityTitle(raw)
        default: return "Unrecognized date"
        }
    }
    static func priorityTitle(_ value: String) -> String {
        ["": "None", "L": "Low", "M": "Medium", "H": "High"][value] ?? value
    }
}
