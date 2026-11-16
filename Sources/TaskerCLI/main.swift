import Foundation
import TaskerCore

private enum Command {
    case categories
    case tasks(TaskStatus, TaskScope)
    case task(UUID, includeNotes: Bool)
    case createTask(TaskDetails)
    case updateTaskStatus(UUID, TaskProgressUpdate)
    case activity(Int64, Int64, TaskScope)

    var writesToStore: Bool {
        switch self {
        case .createTask, .updateTaskStatus: return true
        default: return false
        }
    }

    init(_ arguments: [String]) throws {
        guard arguments.count >= 2 else { throw UsageError.invalid }
        let parameters = Array(arguments.dropFirst(2))
        switch (arguments[0], arguments[1]) {
        case ("categories", "list") where parameters.isEmpty:
            self = .categories
        case ("tasks", "list"):
            let options = try Self.options(parameters, allowed: ["--status", "--category"])
            guard let status = TaskStatus(rawValue: options["--status"] ?? "all") else { throw UsageError.invalid }
            self = try .tasks(status, Self.scope(options["--category"]))
        case ("tasks", "get"):
            guard let first = parameters.first, let id = UUID(uuidString: first),
                  parameters.count == 1 || parameters.dropFirst().elementsEqual(["--include-notes"]) else {
                throw UsageError.invalid
            }
            self = .task(id, includeNotes: parameters.count == 2)
        case ("tasks", "create"):
            let options = try Self.options(parameters, allowed: ["--title", "--notes", "--due-at", "--category"])
            guard let title = options["--title"] else { throw UsageError.invalid }
            let dueAt: Date?
            if let value = options["--due-at"] {
                guard let due = Self.timestamp(value) else { throw UsageError.invalid }
                dueAt = Date(timeIntervalSince1970: Double(due.second))
            } else {
                dueAt = nil
            }
            let categoryID = try Self.scope(options["--category"]).categoryID
            self = .createTask(TaskDetails(title: title, notes: options["--notes"] ?? "",
                                           dueAt: dueAt, categoryID: categoryID))
        case ("tasks", "update-status"):
            guard parameters.count == 3, let id = UUID(uuidString: parameters[0]) else { throw UsageError.invalid }
            switch (parameters[1], parameters[2]) {
            case ("--status", "open"): self = .updateTaskStatus(id, .open)
            case ("--status", "completed"): self = .updateTaskStatus(id, .completed)
            case ("--progress", let value):
                guard let progress = Int(value), (0...100).contains(progress) else { throw UsageError.invalid }
                self = .updateTaskStatus(id, .progress(progress))
            default: throw UsageError.invalid
            }
        case ("activity", "list"):
            let options = try Self.options(parameters, allowed: ["--from", "--to", "--category"])
            guard let from = options["--from"].flatMap(Self.timestamp),
                  let to = options["--to"].flatMap(Self.timestamp), from < to else { throw UsageError.invalid }
            self = try .activity(from.millisecondBound, to.millisecondBound, Self.scope(options["--category"]))
        default:
            throw UsageError.invalid
        }
    }

    private static func options(_ arguments: [String], allowed: Set<String>) throws -> [String: String] {
        guard arguments.count.isMultiple(of: 2) else { throw UsageError.invalid }
        var result: [String: String] = [:]
        for index in stride(from: 0, to: arguments.count, by: 2) {
            let flag = arguments[index]
            guard allowed.contains(flag), result[flag] == nil else { throw UsageError.invalid }
            result[flag] = arguments[index + 1]
        }
        return result
    }

    private static func scope(_ value: String?) throws -> TaskScope {
        guard let value else { return .all }
        if value == "uncategorized" { return .uncategorized }
        guard let id = UUID(uuidString: value) else { throw UsageError.invalid }
        return .category(id)
    }

    private struct Timestamp: Comparable {
        let second: Int64
        let fraction: String

        var millisecondBound: Int64 {
            // With integer event timestamps, ceil preserves both ends of a half-open range.
            let milliseconds = Int64((fraction + "000").prefix(3)) ?? 0
            let hasSubmillisecond = fraction.dropFirst(3).contains { $0 != "0" }
            return second * 1_000 + milliseconds + (hasSubmillisecond ? 1 : 0)
        }

        static func < (lhs: Timestamp, rhs: Timestamp) -> Bool {
            (lhs.second, lhs.fraction) < (rhs.second, rhs.fraction)
        }
    }

    private static func timestamp(_ value: String) -> Timestamp? {
        let pattern = #"^([0-9]{4}-[0-9]{2}-[0-9]{2})[Tt]([0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]+))?([Zz]|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              match.range == NSRange(value.startIndex..., in: value) else { return nil }
        func part(_ index: Int) -> String {
            Range(match.range(at: index), in: value).map { String(value[$0]) } ?? ""
        }
        let local = part(1) + "T" + part(2)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let time = formatter.date(from: local), formatter.string(from: time) == local else { return nil }

        let zone = part(4)
        let hours = Int(zone.dropFirst().prefix(2)) ?? 0
        let minutes = Int(zone.suffix(2)) ?? 0
        let offset = (hours * 60 + minutes) * 60 * (zone.hasPrefix("-") ? -1 : 1)
        let fraction = String(part(3).reversed().drop(while: { $0 == "0" }).reversed())
        return Timestamp(second: Int64(time.timeIntervalSince1970) - Int64(offset), fraction: fraction)
    }

    func execute(in store: TaskStore) throws -> Any {
        switch self {
        case .categories:
            return try store.categories().map { ["id": $0.id.uuidString, "name": $0.name] }
        case let .tasks(status, scope):
            return try store.tasks(status: status, scope: scope).map { taskJSON($0) }
        case let .task(id, includeNotes):
            return try taskJSON(store.task(id: id), includeNotes: includeNotes)
        case let .createTask(details):
            return try taskJSON(store.createTaskRecord(details))
        case let .updateTaskStatus(id, update):
            return try taskJSON(store.updateTaskStatus(id: id, to: update))
        case let .activity(from, to, scope):
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return try store.activity(fromMilliseconds: from, toMilliseconds: to, scope: scope).map { event in
                var json: [String: Any] = [
                    "id": event.id, "task_id": event.taskID.uuidString,
                    "occurred_at": formatter.string(from: event.occurredAt), "kind": event.kind.rawValue,
                    "title": event.title, "category_id": optional(event.categoryID?.uuidString),
                    "category_name": optional(event.categoryName)
                ]
                if let before = event.progressBefore { json["progress_before"] = before }
                if let after = event.progressAfter { json["progress_after"] = after }
                if let fields = event.changedFields { json["changed_fields"] = fields }
                return json
            }
        }
    }

    private func taskJSON(_ task: TaskRecord, includeNotes: Bool = false) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        var json: [String: Any] = [
            "id": task.id.uuidString, "title": task.details.title,
            "category_id": optional(task.details.categoryID?.uuidString),
            "category_name": optional(task.categoryName),
            "due_at": optional(task.details.dueAt.map(formatter.string)),
            "progress": task.progress, "position": task.position
        ]
        if includeNotes { json["notes"] = task.details.notes }
        return json
    }

    private func optional<T>(_ value: T?) -> Any {
        value as Any? ?? NSNull()
    }
}

private enum UsageError: Error {
    case invalid
}

private func fail(_ code: Int32, _ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

private let usage = """
    tasker-cli categories list
    tasker-cli tasks list [--status all|open|completed] [--category UUID|uncategorized]
    tasker-cli tasks get UUID [--include-notes]
    tasker-cli tasks create --title TITLE [--notes TEXT] [--due-at RFC3339] [--category UUID|uncategorized]
    tasker-cli tasks update-status UUID (--status open|completed | --progress 0-100)
    tasker-cli activity list --from RFC3339 --to RFC3339 [--category UUID|uncategorized]
    """

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["--help"] {
        print(usage)
        exit(0)
    }
    let command = try Command(arguments)
    let store = try TaskStore(readOnly: !command.writesToStore)
    let result: [String: Any] = ["schema_version": 1, "data": try command.execute(in: store)]
    let json = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
    FileHandle.standardOutput.write(json + Data([10]))
} catch UsageError.invalid {
    fail(2, "无效的命令或参数。用法\n\(usage)")
} catch let error as TaskerError {
    switch error {
    case .invalidTitle, .invalidProgress: fail(2, error.localizedDescription)
    case .taskNotFound, .categoryNotFound: fail(3, error.localizedDescription)
    default: fail(4, error.localizedDescription)
    }
} catch {
    fail(4, error.localizedDescription)
}
