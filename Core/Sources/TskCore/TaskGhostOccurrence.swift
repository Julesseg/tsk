import Foundation

public struct TaskGhostOccurrence: Equatable, Identifiable, Sendable {
    public struct ID: Hashable, Sendable {
        public let templateID: UUID
        public let position: Int
    }

    public let id: ID
    public let task: TaskRecord
    private let template: TaskRecord

    static func project(on day: Date, at now: Date, calendar: Calendar, records: [TaskRecord]) -> [Self] {
        guard let interval = calendar.dateInterval(of: .day, for: day), interval.start >= calendar.startOfDay(for: now) else { return [] }
        return project(in: interval, calendar: calendar, records: records, firstPerDay: false).sorted {
            if TaskPlannerOrder.precedes($0.task, $1.task, on: interval.start, calendar: calendar) { return true }
            if TaskPlannerOrder.precedes($1.task, $0.task, on: interval.start, calendar: calendar) { return false }
            return $0.id.position < $1.id.position
        }
    }

    static func project(in interval: DateInterval, calendar: Calendar, records: [TaskRecord], firstPerDay: Bool) -> [Self] {
        var occupied: [UUID: Set<Int>] = [:]
        for task in records {
            if let parent = task.attributes["parent"].flatMap(UUID.init(uuidString:)), let position = task.occurrenceIndex {
                occupied[parent, default: []].insert(position)
            }
        }
        return records.flatMap { template -> [Self] in
            guard template.status == "recurring", !template.isOccurrence,
                  template.attributes["rtype"].map({ $0 == "periodic" }) != false,
                  let first = template.deadline, TaskRecurrenceSchedule.valid(first),
                  let rule = template.attributes["recur"],
                  let schedule = try? TaskRecurrenceSchedule(rule: rule, timeZone: calendar.timeZone.identifier, projecting: true)
            else { return [] }
            let until = planningDate(template.attributes["until"])
            guard template.attributes["until"] == nil || until != nil else { return [] }
            let offset = template.plannedDate?.timeIntervalSince(first) ?? 0
            let lower = interval.start.addingTimeInterval(-offset)
            let upper = interval.end.addingTimeInterval(-offset)
            guard lower.timeIntervalSince1970 <= 253402300799, upper.timeIntervalSince1970 > 0 else { return [] }
            let generated = template.attributes["mask"]?.utf8.count ?? 0
            let positions = occupied[template.id] ?? []
            var due = first
            var position = 0
            if let step = schedule.fixedSeconds {
                position = max(generated, Int(max(0, ceil(lower.timeIntervalSince(first) / step))))
                if let until {
                    // Taskwarrior includes the first due date strictly after Until.
                    let last = max(0, floor(until.timeIntervalSince(first) / step) + 1)
                    guard Double(position) <= last else { return [] }
                }
                due = first.addingTimeInterval(Double(position) * step)
            }
            var ghosts: [Self] = []
            while due < upper, TaskRecurrenceSchedule.valid(due) {
                if due >= lower, position >= generated, !positions.contains(position) {
                    var task = template
                    for field in TaskDateField.allCases {
                        guard let original = template.attributes[field.attribute], planningDate(original) != nil else { continue }
                        let date = field == .deadline ? due : due.addingTimeInterval(offset)
                        let seconds = String(Int(date.timeIntervalSince1970))
                        task.attributes[field.attribute] = seconds
                        task.attributes[field.precisionAttribute] = switch template.attributes[field.precisionAttribute] {
                        case "v1:\(original):timed": "v1:\(seconds):timed"
                        case "v1:\(original):untimed": "v1:\(seconds):untimed"
                        default: nil
                        }
                    }
                    ghosts.append(Self(id: ID(templateID: template.id, position: position), task: task, template: template))
                    if firstPerDay, let step = schedule.fixedSeconds,
                       let end = calendar.dateInterval(of: .day, for: due.addingTimeInterval(offset))?.end {
                        let count = max(1, ceil(end.timeIntervalSince(due.addingTimeInterval(offset)) / step))
                        let next = due.addingTimeInterval(count * step)
                        if let until, next.addingTimeInterval(-step) > until { break }
                        position += Int(count)
                        due = next
                        continue
                    }
                }
                guard until.map({ due <= $0 }) != false, let next = try? schedule.next(due), next > due else { break }
                due = next
                position += 1
            }
            return ghosts
        }
    }

    func templateChanges(_ changes: TaskAttributePatch, draft: TaskDraft, current: TaskRecord, calendar: Calendar) throws -> TaskAttributePatch {
        guard current.status == "recurring", !current.isOccurrence else { throw TaskManagementError.unsupportedTaskKind }
        let fields = TaskDateField.allCases.filter { changes.keys.contains($0.attribute) || changes.keys.contains($0.precisionAttribute) }
        guard !fields.isEmpty else { return changes }
        let anchorKeys = ["recur", "due", "scheduled", TaskScheduledDate.attribute, TaskScheduledDate.deadlineAttribute]
        guard anchorKeys.allSatisfy({ current.attributes[$0] == template.attributes[$0] }),
              let projectedDue = task.deadline, let firstDue = template.deadline else { throw TaskSeriesMetadataError.stalePreview }

        var patch = changes
        var translated = TaskDraft(attributes: current.attributes)
        var due = firstDue
        var previewDue = projectedDue
        if fields.contains(.deadline) {
            guard var deadline = draft.dateIntent(for: .deadline, calendar: calendar) else { throw TaskReschedulingError.invalidDate }
            previewDue = deadline.date
            due = try matchingFirstDue(for: previewDue, relativeTo: firstDue, projectedDue: projectedDue, calendar: calendar)
            deadline.date = due
            translated.setDateIntent(deadline, for: .deadline)
        }
        if fields.contains(.scheduled) || fields.contains(.deadline) {
            var scheduled = draft.dateIntent(for: .scheduled, calendar: calendar)
            if var date = scheduled {
                date.date = due.addingTimeInterval(date.date.timeIntervalSince(previewDue))
                guard TaskRecurrenceSchedule.valid(date.date) else { throw TaskReschedulingError.invalidDate }
                scheduled = date
            } else if draft.attributes["scheduled"] != nil {
                throw TaskReschedulingError.invalidDate
            }
            translated.setDateIntent(scheduled, for: .scheduled)
        }
        for field in TaskDateField.allCases {
            guard fields.contains(field) || translated.attributes[field.attribute] != current.attributes[field.attribute] else { continue }
            patch.updateValue(translated.attributes[field.attribute], forKey: field.attribute)
            patch.updateValue(translated.attributes[field.precisionAttribute], forKey: field.precisionAttribute)
        }
        return patch
    }

    private func matchingFirstDue(for target: Date, relativeTo first: Date, projectedDue: Date, calendar: Calendar) throws -> Date {
        let schedule = try TaskRecurrenceSchedule(rule: template.attributes["recur"] ?? "", timeZone: calendar.timeZone.identifier, projecting: true)
        let estimate = first.addingTimeInterval(target.timeIntervalSince(projectedDue))
        // A short month can clip the day by up to three days.
        for adjustment in [0, -1, 1, -2, 2, -3, 3] {
            guard let candidate = calendar.date(byAdding: .day, value: adjustment, to: estimate),
                  TaskRecurrenceSchedule.valid(candidate), schedule.rule.supportsFirstDue(candidate.timeIntervalSince1970),
                  (try? schedule.projectedDate(first: candidate, position: id.position)) == target else { continue }
            return candidate
        }
        throw TaskRecurrenceError.unrepresentableProjectedDeadline
    }
}
