import Foundation

public struct TaskSortRule: Codable, Equatable, Identifiable {
    public enum Field: String, CaseIterable, Codable {
        case priority, creationTime, completionTime
    }

    public enum Direction: String, Codable {
        case ascending, descending, ignored
    }

    public let field: Field
    public var direction: Direction
    public var id: Field { field }

    public init(_ field: Field, _ direction: Direction) {
        self.field = field
        self.direction = direction
    }

    public static func sorted(_ tasks: [TaskRecord], by rules: [Self], priorities: [TaskPriority]) -> [TaskRecord] {
        let active = rules.filter { $0.direction != .ignored }
        let ranks = Dictionary(uniqueKeysWithValues: priorities.map { ($0.id, $0.position) })
        return tasks.sorted { lhs, rhs in
            for rule in active {
                let comparison: ComparisonResult
                switch rule.field {
                case .priority:
                    let left = lhs.details.priorityID.flatMap { ranks[$0] }
                    let right = rhs.details.priorityID.flatMap { ranks[$0] }
                    // The management list is ordered highest first.
                    let direction: Direction = rule.direction == .descending ? .ascending : .descending
                    comparison = compare(left, right, direction)
                case .creationTime:
                    comparison = compare(lhs.createdAt, rhs.createdAt, rule.direction)
                case .completionTime:
                    comparison = compare(lhs.completedAt, rhs.completedAt, rule.direction)
                }
                if comparison != .orderedSame { return comparison == .orderedAscending }
            }
            return lhs.position < rhs.position
        }
    }

    private static func compare<Value: Comparable>(_ lhs: Value?, _ rhs: Value?, _ direction: Direction)
        -> ComparisonResult {
        switch (lhs, rhs) {
        case let (left?, right?) where left != right:
            let comesFirst = direction == .ascending ? left < right : left > right
            return comesFirst ? .orderedAscending : .orderedDescending
        case (_?, nil): return .orderedAscending
        case (nil, _?): return .orderedDescending
        default: return .orderedSame
        }
    }
}
