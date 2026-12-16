import Foundation

public protocol TaskAtomicSnapshotMutatingReplica: TaskAtomicMutatingReplica {
    func updateAtomically(_ updates: [TaskAtomicUpdate], expecting records: [TaskRecord]) async throws -> [TaskRecord]
}

public struct TaskSeriesMetadataPreview: Sendable {
    public let template: TaskRecord
    public let affected: [TaskRecord]
    public let cutoff: Date
    public let updates: [TaskAtomicUpdate]
    let snapshot: [TaskRecord]
}

public enum TaskSeriesMetadataError: Error, LocalizedError, Sendable {
    case stalePreview
    case invalidSeries
    case statusMismatch(position: Int, actual: String, expected: String)
    case unsupportedField(String)

    public var errorDescription: String? {
        switch self {
        case .stalePreview: "Tasks changed after this preview. Preview the series again before saving."
        case .invalidSeries: "The series contains inconsistent links, dates, or bookkeeping. No tasks were changed."
        case .statusMismatch(let position, let actual, let expected):
            "Occurrence \(position) is \(actual), but the template marks it as \(expected). Sync and try again. If the mismatch remains, check the series in Taskwarrior. No tasks were changed."
        case .unsupportedField(let name): "The \(name) field is not part of series metadata. Use its dedicated action."
        }
    }
}

extension TaskManager {
    func updateOccurrenceSeries(_ selected: TaskRecord, draft: TaskRowDraft, changes: TaskAttributePatch, notes: TaskAttributePatch) async throws -> TaskRecord {
        let snapshot = try await replica.tasks()
        guard snapshot.contains(selected), selected.canComplete else {
            throw TaskManagementError.storage("This occurrence changed before the save. No tasks were changed.")
        }
        let (template, index) = try occurrencePosition(selected, in: snapshot)
        let instant = now()
        let series = try TaskSeriesRecords(records: snapshot, id: template.id, cutoff: instant)
        let following = series.children.filter { $0.status == "pending" && ($0.occurrenceIndex ?? -1) > index }
        let others = [template] + following
        let newNote = try draft.hasNewNote ? selected.nextAnnotationReference(at: instant, alsoOn: others) : nil
        var sharedChanges = changes
        for key in changes.keys where TaskRowDraft.isScheduledAttribute(key) {
            sharedChanges.removeValue(forKey: key)
        }
        let deadline = TaskDateField.deadline
        let editsDeadline = changes.keys.contains(deadline.attribute) || changes.keys.contains(deadline.precisionAttribute)
        let updates = try ([selected] + others).compactMap { record -> TaskAtomicUpdate? in
            let isSelected = record.id == selected.id
            var patch = try TaskOrganization.normalizedChanges(isSelected ? changes : sharedChanges, original: record.attributes)
            if editsDeadline {
                guard let intent = draft.taskDraft.dateIntent(for: .deadline, calendar: calendar),
                      let previous = selected.deadline, let due = record.dateIntent(for: .deadline, calendar: calendar) else { throw TaskReschedulingError.invalidDate }
                var target = intent
                if !isSelected {
                    if intent.hasTime {
                        target.date = due.date.addingTimeInterval(intent.date.timeIntervalSince(previous))
                    } else {
                        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: previous), to: calendar.startOfDay(for: intent.date)).day ?? 0
                        guard let shifted = calendar.date(byAdding: .day, value: days, to: due.date) else { throw TaskReschedulingError.invalidDate }
                        target.date = shifted
                    }
                    if draft.original.dateIntent(for: .deadline, calendar: calendar)?.hasTime == intent.hasTime {
                        target.hasTime = due.hasTime
                    }
                }
                let value = try TaskDateChange.exact(target).patch(for: record, field: deadline, calendar: calendar)
                for key in [deadline.attribute, deadline.precisionAttribute] { patch[key] = value[key] }
            }
            for (key, value) in notes { patch.updateValue(value, forKey: key) }
            if let newNote { patch[newNote] = draft.noteInput }
            try validateScheduledChange(patch, original: record.attributes, at: instant)
            var edited = record
            for (key, value) in patch { edited.attributes[key] = value }
            if record.status == "pending", TaskManualOrder.plannerGroup(edited, calendar: calendar) != TaskManualOrder.plannerGroup(record, calendar: calendar) {
                edited.attributes[TaskManualOrder.plannerAttribute] = nil
            }
            patch = edited.attributes.changes(comparedTo: record.attributes)
            guard !patch.isEmpty else { return nil }
            patch["modified"] = String(Int(instant.timeIntervalSince1970))
            return TaskAtomicUpdate(id: record.id, expected: record.attributes, changes: patch)
        }
        guard !updates.isEmpty else { return selected }
        guard let atomic = replica as? any TaskAtomicSnapshotMutatingReplica else { throw TaskManagementError.storage("This adapter cannot save series changes atomically.") }
        let saved = try await atomic.updateAtomically(updates, expecting: snapshot)
        await localChangeWasCommitted(tasks: saved)
        return saved.first { $0.id == selected.id } ?? selected
    }

    public func previewSeriesMetadata(id: UUID, changes: TaskAttributePatch, addingAnnotation: String = "") async throws -> TaskSeriesMetadataPreview {
        let lease = try await beginMutation()
        defer { endMutation(lease) }
        let snapshot = try await replica.tasks().sorted { $0.id.uuidString < $1.id.uuidString }
        guard let template = snapshot.first(where: { $0.id == id }) else { throw TaskManagementError.taskNotFound(id) }
        guard template.status == "recurring", template.attributes["parent"] == nil else { throw TaskManagementError.unsupportedTaskKind }
        let cutoff = now()
        var patch = changes
        for (key, value) in changes {
            if ["description", "project", "priority"].contains(key) || key.utf8.starts(with: "tag_".utf8) { continue }
            if key.utf8.starts(with: "annotation_".utf8) {
                guard template.attributes[key] != nil, let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TaskManagementError.emptyAnnotation }
            } else { throw TaskSeriesMetadataError.unsupportedField(key) }
        }
        if changes.keys.contains("description") {
            let text = (changes["description"] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { throw TaskManagementError.emptyDescription }
            patch["description"] = text
        }
        let series = try TaskSeriesRecords(records: snapshot, id: id, cutoff: cutoff)
        let children = series.children
        let affected = series.affected
        if !addingAnnotation.isEmpty {
            guard !addingAnnotation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TaskManagementError.emptyAnnotation }
            guard let initial = Int64(exactly: cutoff.timeIntervalSince1970.rounded(.towardZero)) else { throw TaskManagementError.invalidAnnotationTimestamp }
            var timestamp = initial
            while ([template] + children).contains(where: { $0.attributes["annotation_\(timestamp)"] != nil }) {
                let next = timestamp.addingReportingOverflow(1)
                guard !next.overflow else { throw TaskManagementError.invalidAnnotationTimestamp }
                timestamp = next.partialValue
            }
            patch["annotation_\(timestamp)"] = addingAnnotation
        }
        let updates = try ([template] + affected).map { record in
            var normalized = try TaskOrganization.normalizedChanges(patch, original: record.attributes)
            for (key, value) in normalized where value.matchesBytes(record.attributes[key]) { normalized.removeValue(forKey: key) }
            if !normalized.isEmpty { normalized["modified"] = String(Int(cutoff.timeIntervalSince1970)) }
            return TaskAtomicUpdate(id: record.id, expected: record.attributes, changes: normalized)
        }
        return TaskSeriesMetadataPreview(template: template, affected: affected, cutoff: cutoff, updates: updates, snapshot: snapshot)
    }

    public func applySeriesMetadata(_ preview: TaskSeriesMetadataPreview) async throws -> TaskRecord {
        let lease = try await beginMutation()
        defer { endMutation(lease) }
        let current = try await replica.tasks().sorted { $0.id.uuidString < $1.id.uuidString }
        guard current == preview.snapshot else { throw TaskSeriesMetadataError.stalePreview }
        guard preview.affected.allSatisfy({ ($0.deadline ?? .distantPast) >= now() }) else { throw TaskSeriesMetadataError.stalePreview }
        guard preview.updates.contains(where: { !$0.changes.isEmpty }) else { return preview.template }
        guard let atomic = replica as? any TaskAtomicSnapshotMutatingReplica else { throw TaskManagementError.storage("This adapter cannot save a series against its complete preview snapshot.") }
        let saved = try await atomic.updateAtomically(preview.updates, expecting: preview.snapshot)
        guard let template = saved.first(where: { $0.id == preview.template.id }) else { throw TaskManagementError.storage("The atomic series save returned no template.") }
        await localChangeWasCommitted(tasks: saved)
        return template
    }
}
