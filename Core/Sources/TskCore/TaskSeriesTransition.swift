import Foundation

public struct TaskAtomicCreate: Codable, Sendable {
    public let id: UUID
    public let attributes: TaskAttributes
    public init(id: UUID, attributes: TaskAttributes) { self.id = id; self.attributes = attributes }
}

public protocol TaskAtomicTransitionReplica: TaskAtomicSnapshotMutatingReplica {
    func commitAtomically(creating: [TaskAtomicCreate], updating: [TaskAtomicUpdate], expecting: [TaskRecord]) async throws -> [TaskRecord]
}

public enum TaskSeriesOffsetChange: Equatable, Sendable {
    case preserve, clear, set(Int64)
}

public struct TaskSeriesTransitionDraft: Sendable {
    public var effectiveDate: Date
    public var firstDue: Date
    public var recurrence: String
    public var generatorTimeZone: String
    public var planned: TaskSeriesOffsetChange
    public var until: Date?

    public init(effectiveDate: Date, firstDue: Date, recurrence: String, generatorTimeZone: String, planned: TaskSeriesOffsetChange = .preserve, until: Date? = nil) {
        self.effectiveDate = effectiveDate; self.firstDue = firstDue; self.recurrence = recurrence; self.generatorTimeZone = generatorTimeZone
        self.planned = planned; self.until = until
    }
}

public struct TaskSeriesTransitionPreview: Sendable {
    public let original: TaskRecord
    public let successor: TaskRecord
    public let affected: [TaskRecord]
    public let moved: [TaskRecord]
    public let effectiveDate: Date
    public let generatorTimeZone: String
    public let nextGeneratorDue: Date
    public let upcomingDates: [Date]
    let validThrough: Date
    let snapshot: [TaskRecord]
    let updates: [TaskAtomicUpdate]
}

extension TaskManager {
    public func currentSeriesUpcomingDates(from taskID: UUID, generatorTimeZone: String) async throws -> [Date] {
        let instant = now()
        let snapshot = try await replica.tasks()
        let template = try frequencyTemplate(from: taskID, in: snapshot)
        let series = try TaskSeriesRecords(records: snapshot, id: template.id, cutoff: instant)
        let (dates, until) = try seriesHorizon(series, cutoff: instant, timeZone: generatorTimeZone)
        let schedule = try TaskRecurrenceSchedule(rule: template.attributes["recur"] ?? "", timeZone: generatorTimeZone)
        let next = dates.last!
        let canGenerate = next >= instant && until.map { end in dates.dropLast().last.map { $0 <= end } ?? true } != false
        let projected = canGenerate ? schedule.upcomingDates(startingWith: [next], until: until) : []
        return Array((series.affected.compactMap(\.deadline) + projected).sorted().prefix(4))
    }

    public func previewSeriesFrequency(from taskID: UUID, recurrence: String, generatorTimeZone: String) async throws -> TaskSeriesTransitionPreview {
        let lease = try await beginMutation()
        defer { endMutation(lease) }
        let instant = now()
        let snapshot = try await replica.tasks().sorted { $0.id.uuidString < $1.id.uuidString }
        let template = try frequencyTemplate(from: taskID, in: snapshot)
        let series = try TaskSeriesRecords(records: snapshot, id: template.id, cutoff: instant)
        let rule = try TaskRecurrenceRule(recurrence)
        guard rule.rawValue != template.attributes["recur"] else { throw TaskSeriesTransitionError.unchangedFrequency }
        let (dates, until) = try seriesHorizon(series, cutoff: instant, timeZone: generatorTimeZone)
        let nextUngenerated = dates.count - 1
        let upcoming = series.children.compactMap { record -> (index: Int, record: TaskRecord)? in
            guard record.status == "pending", let index = record.occurrenceIndex, dates[index] >= instant else { return nil }
            return (index, record)
        }.sorted { $0.index < $1.index }
        let affected = upcoming.map(\.record)
        let position = upcoming.first?.index ?? nextUngenerated
        guard dates[position] >= instant,
              !affected.isEmpty || until.map({ nextUngenerated == 0 || dates[nextUngenerated - 1] <= $0 }) != false else {
            throw TaskSeriesTransitionError.noUpcomingOccurrence
        }
        let draft = TaskSeriesTransitionDraft(effectiveDate: instant, firstDue: dates[position], recurrence: rule.rawValue, generatorTimeZone: generatorTimeZone, until: until)
        return try makeSeriesTransition(series, affected: affected, draft: draft, instant: instant, snapshot: snapshot, validThrough: dates[position])
    }

    private func frequencyTemplate(from id: UUID, in records: [TaskRecord]) throws -> TaskRecord {
        guard let task = records.first(where: { $0.id == id }) else { throw TaskManagementError.taskNotFound(id) }
        if task.status == "recurring", !task.isOccurrence { return task }
        return try occurrencePosition(task, in: records).0
    }

    public func previewSeriesTransition(id: UUID, draft: TaskSeriesTransitionDraft) async throws -> TaskSeriesTransitionPreview {
        let lease = try await beginMutation()
        defer { endMutation(lease) }
        let instant = now()
        let cutoff = max(draft.effectiveDate, instant)
        let snapshot = try await replica.tasks().sorted { $0.id.uuidString < $1.id.uuidString }
        let series = try TaskSeriesRecords(records: snapshot, id: id, cutoff: cutoff)
        _ = try seriesHorizon(series, cutoff: cutoff, timeZone: draft.generatorTimeZone)
        let validThrough = min(draft.firstDue, series.affected.first?.deadline ?? .distantFuture)
        return try makeSeriesTransition(series, affected: series.affected, draft: draft, instant: instant, snapshot: snapshot, validThrough: validThrough)
    }

    private func makeSeriesTransition(_ series: TaskSeriesRecords, affected: [TaskRecord], draft: TaskSeriesTransitionDraft,
                                      instant: Date, snapshot: [TaskRecord], validThrough: Date) throws -> TaskSeriesTransitionPreview {
        guard TaskRecurrenceSchedule.valid(draft.effectiveDate), TaskRecurrenceSchedule.valid(draft.firstDue),
              let firstSeconds = Int64(exactly: draft.firstDue.timeIntervalSince1970.rounded(.towardZero)) else { throw TaskSeriesTransitionError.invalidDate }
        let cutoff = max(draft.effectiveDate, instant)
        let first = Date(timeIntervalSince1970: Double(firstSeconds))
        guard first >= cutoff else { throw TaskSeriesTransitionError.invalidDate }
        guard series.template.deadline != nil, series.template.attributes["rtype"] == nil || series.template.attributes["rtype"] == "periodic" else { throw TaskSeriesMetadataError.invalidSeries }
        let schedule = try TaskRecurrenceSchedule(rule: draft.recurrence, timeZone: draft.generatorTimeZone)
        let dates = try schedule.dates(first: first, count: max(2, affected.count + 1))
        if let until = draft.until {
            guard TaskRecurrenceSchedule.valid(until), until >= first, affected.isEmpty || dates[affected.count - 1] <= until else { throw TaskSeriesTransitionError.untilBeforeRetainedOccurrence }
        }
        let timestamp = String(Int(instant.timeIntervalSince1970))
        let successorID = UUID()
        var attributes = series.template.attributes
        for key in ["uuid", "id", "parent", "imask", "mask", "end", "start"] { attributes.removeValue(forKey: key) }
        attributes["status"] = "recurring"; attributes["entry"] = timestamp; attributes["modified"] = timestamp
        attributes["due"] = String(firstSeconds); attributes["recur"] = schedule.rule.rawValue; attributes["rtype"] = "periodic"
        attributes["until"] = draft.until.map { String(Int($0.timeIntervalSince1970)) }
        attributes["scheduled"] = try shifted("scheduled", change: draft.planned, record: series.template, due: first)
        attributes["wait"] = try shifted("wait", change: .preserve, record: series.template, due: first)
        for field in TaskDateField.allCases {
            attributes[field.precisionAttribute] = field == .deadline || draft.planned == .preserve
                ? shiftedPrecision(field, record: series.template, seconds: attributes[field.attribute]) : nil
        }
        var moved: [TaskRecord] = []
        var updates: [TaskAtomicUpdate] = []
        var oldMask = Array((series.template.attributes["mask"] ?? "").utf8)
        var newMask: [UInt8] = []
        for (position, original) in affected.enumerated() {
            var patch: TaskAttributePatch = ["parent": successorID.uuidString.lowercased(), "imask": String(position), "due": String(Int(dates[position].timeIntervalSince1970)), "recur": schedule.rule.rawValue, "rtype": "periodic", "modified": timestamp]
            patch.updateValue(try shifted("scheduled", change: draft.planned, record: original, due: dates[position]), forKey: "scheduled")
            patch.updateValue(try shifted("wait", change: .preserve, record: original, due: dates[position]), forKey: "wait")
            patch.updateValue(attributes["until"], forKey: "until")
            for field in TaskDateField.allCases {
                let precision = field == .deadline || draft.planned == .preserve
                    ? shiftedPrecision(field, record: original, seconds: patch[field.attribute] ?? nil) : nil
                patch.updateValue(precision, forKey: field.precisionAttribute)
            }
            var record = original
            for (key, value) in patch { record.attributes[key] = value }
            moved.append(record)
            updates.append(TaskAtomicUpdate(id: original.id, expected: original.attributes, changes: patch))
            oldMask[original.occurrenceIndex!] = 88
            newMask.append(FilterVirtualTag.isWaiting(record, at: instant) ? 87 : 45)
        }
        if !newMask.isEmpty { attributes["mask"] = String(decoding: newMask, as: UTF8.self) }
        var retirement: TaskAttributePatch = ["status": "deleted", "end": timestamp, "modified": timestamp]
        if series.template.attributes["mask"] != nil { retirement["mask"] = String(decoding: oldMask, as: UTF8.self) }
        updates.insert(TaskAtomicUpdate(id: series.template.id, expected: series.template.attributes, changes: retirement), at: 0)
        let upcoming = schedule.upcomingDates(startingWith: Array(dates.prefix(min(4, affected.count + 1))), until: draft.until)
        return TaskSeriesTransitionPreview(original: series.template, successor: TaskRecord(id: successorID, attributes: attributes), affected: affected, moved: moved, effectiveDate: cutoff, generatorTimeZone: draft.generatorTimeZone, nextGeneratorDue: dates[affected.count], upcomingDates: upcoming, validThrough: min(first, validThrough), snapshot: snapshot, updates: updates)
    }

    public func applySeriesTransition(_ preview: TaskSeriesTransitionPreview) async throws -> TaskRecord {
        let lease = try await beginMutation()
        defer { endMutation(lease) }
        guard try await replica.tasks().sorted(by: { $0.id.uuidString < $1.id.uuidString }) == preview.snapshot,
              preview.validThrough >= now() else { throw TaskSeriesMetadataError.stalePreview }
        guard let atomic = replica as? any TaskAtomicTransitionReplica else { throw TaskManagementError.storage("This adapter cannot create and update a series in one transaction.") }
        let result = try await atomic.commitAtomically(creating: [TaskAtomicCreate(id: preview.successor.id, attributes: preview.successor.attributes)], updating: preview.updates, expecting: preview.snapshot)
        guard let successor = result.first(where: { $0.id == preview.successor.id }) else { throw TaskManagementError.storage("The atomic transition returned no successor template.") }
        await localChangeWasCommitted(tasks: result)
        return successor
    }

    private func seriesHorizon(_ series: TaskSeriesRecords, cutoff: Date, timeZone: String) throws -> (dates: [Date], until: Date?) {
        let mask = Array((series.template.attributes["mask"] ?? "").utf8)
        let positions = Set(series.children.compactMap(\.occurrenceIndex))
        guard mask.enumerated().allSatisfy({ [43, 88].contains($0.element) || positions.contains($0.offset) }),
              let first = series.template.deadline, let rule = series.template.attributes["recur"] else { throw TaskSeriesTransitionError.incompleteGeneratorHorizon }
        let schedule = try TaskRecurrenceSchedule(rule: rule, timeZone: timeZone)
        let dates = try schedule.dates(first: first, count: mask.count + 1)
        let until = planningDate(series.template.attributes["until"])
        if series.template.attributes["until"] != nil, until == nil { throw TaskSeriesMetadataError.invalidSeries }
        let exhausted = until.map { mask.count > 0 && dates[mask.count - 1] > $0 } ?? false
        guard exhausted || dates[mask.count] >= cutoff else { throw TaskSeriesTransitionError.incompleteGeneratorHorizon }
        return (dates, until)
    }

    private func shifted(_ key: String, change: TaskSeriesOffsetChange, record: TaskRecord, due: Date) throws -> String? {
        let offset: Int64
        switch change {
        case .clear: return nil
        case .set(let seconds): offset = seconds
        case .preserve:
            guard let raw = record.attributes[key] else { return nil }
            guard let value = Int64(raw), let oldDue = record.attributes["due"].flatMap(Int64.init) else { throw TaskSeriesTransitionError.invalidOffset }
            let difference = value.subtractingReportingOverflow(oldDue)
            guard !difference.overflow else { throw TaskSeriesTransitionError.invalidOffset }
            offset = difference.partialValue
        }
        let result = due.timeIntervalSince1970 + Double(offset)
        guard result.isFinite, result > 0, result <= 253402300799, let seconds = Int64(exactly: result) else { throw TaskSeriesTransitionError.invalidOffset }
        return String(seconds)
    }

    private func shiftedPrecision(_ field: TaskDateField, record: TaskRecord, seconds: String?) -> String? {
        guard let seconds, let old = record.attributes[field.attribute], let hint = record.attributes[field.precisionAttribute] else { return nil }
        if hint == "v1:\(old):timed" { return "v1:\(seconds):timed" }
        if hint == "v1:\(old):untimed" { return "v1:\(seconds):untimed" }
        return nil
    }
}

extension TaskRecord {
    public var isRetiredRecurringTemplate: Bool { status == "deleted" && attributes["parent"] == nil && attributes["recur"] != nil }
}
