import Foundation

struct TaskSeriesRecords {
    let template: TaskRecord
    let children: [TaskRecord]
    let affected: [TaskRecord]

    init(records: [TaskRecord], id: UUID, cutoff: Date) throws {
        guard let template = records.first(where: { $0.id == id }) else { throw TaskManagementError.taskNotFound(id) }
        guard template.status == "recurring", template.attributes["parent"] == nil else { throw TaskManagementError.unsupportedTaskKind }
        let children = records.filter { UUID(uuidString: $0.attributes["parent"] ?? "") == id }
        let statuses = try template.attributes["mask"]?.map { marker in
            switch marker {
            case "-", "W": return "pending"
            case "+": return "completed"
            case "X": return "deleted"
            default: throw TaskSeriesMetadataError.invalidSeries
            }
        }
        var positions = Set<Int>()
        var affected: [TaskRecord] = []
        for child in children {
            guard let index = child.occurrenceIndex,
                  let statuses, index < statuses.count, positions.insert(index).inserted else { throw TaskSeriesMetadataError.invalidSeries }
            let expected = statuses[index]
            guard child.status == expected else {
                throw TaskSeriesMetadataError.statusMismatch(position: index + 1, actual: child.status, expected: expected)
            }
            if child.status == "pending" {
                guard let due = child.deadline else { throw TaskSeriesMetadataError.invalidSeries }
                if due >= cutoff { affected.append(child) }
            }
        }
        self.template = template
        self.children = children
        self.affected = affected.sorted { ($0.deadline ?? .distantFuture, $0.id.uuidString) < ($1.deadline ?? .distantFuture, $1.id.uuidString) }
    }
}
