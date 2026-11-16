import Foundation

public final class TaskStore {
    public static var defaultURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "Tasker", directoryHint: .isDirectory)
            .appending(path: "tasks.sqlite3")
    }

    private let queue = DispatchQueue(label: "Tasker.SQLite")
    private let db: SQLite
    private let now: () -> Date
    private let readOnly: Bool

    public init(url: URL = TaskStore.defaultURL, readOnly: Bool = false, now: @escaping () -> Date = Date.init) throws {
        if !readOnly {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let db = try SQLite(url: url, readOnly: readOnly)
        self.db = db
        self.now = now
        self.readOnly = readOnly
        if readOnly {
            let version = try Self.version(db)
            guard (1...3).contains(version) else { throw TaskerError.unsupportedVersion(version) }
        } else {
            try db.script("PRAGMA foreign_keys = ON")
            try db.transaction(writing: true) {
                let version = try Self.version(db)
                guard (0...3).contains(version) else { throw TaskerError.unsupportedVersion(version) }
                if version == 0 { try db.script(Self.schema) }
                if version < 2 { try db.script(Self.priorityMigration) }
                if version < 3 { try db.script(Self.taskDatesMigration) }
            }
        }
    }

    public func snapshot() throws -> TaskSnapshot {
        try read { try loadSnapshot() }
    }

    public func categories() throws -> [Category] {
        try read { try loadCategories() }
    }

    public func tasks(status: TaskStatus = .all, scope: TaskScope = .all) throws -> [TaskRecord] {
        try read { try loadTasks(status: status, scope: scope) }
    }

    public func task(id: UUID) throws -> TaskRecord {
        try read { try loadTask(id) }
    }

    public func activity(fromMilliseconds: Int64, toMilliseconds: Int64, scope: TaskScope = .all) throws -> [TaskEvent] {
        try read {
            var sql = """
                SELECT id, task_id, occurred_at, kind, title, category_id, category_name,
                       progress_before, progress_after, changed_fields
                FROM task_events WHERE occurred_at >= ? AND occurred_at < ?
                """
            var args: [SQLValue] = [.integer(fromMilliseconds), .integer(toMilliseconds)]
            Self.addScope(scope, column: "category_id", sql: &sql, args: &args)
            return try db.query(sql + " ORDER BY occurred_at, id", args) { row in
                guard let id = row.integer(0), let taskID = try row.uuid(1),
                      let occurredAt = row.integer(2), let kind = row.text(3).flatMap(TaskEvent.Kind.init),
                      let title = row.text(4) else { throw TaskerError.database("活动数据不完整") }
                return TaskEvent(
                    id: id, taskID: taskID, occurredAt: Date(timeIntervalSince1970: Double(occurredAt) / 1_000),
                    kind: kind, title: title, categoryID: try row.uuid(5), categoryName: row.text(6),
                    progressBefore: row.integer(7).map(Int.init), progressAfter: row.integer(8).map(Int.init),
                    changedFields: try row.text(9).map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) }
                )
            }
        }
    }

    public func createTask(_ details: TaskDetails) throws -> TaskSnapshot {
        try write { _ = try insertTask(details) }
    }

    public func createTaskRecord(_ details: TaskDetails) throws -> TaskRecord {
        try writeTransaction { try insertTask(details) }
    }

    public func updateTask(id: UUID, details: TaskDetails, createdAt: Date? = nil,
                           completedAt: Date? = nil) throws -> TaskSnapshot {
        try write {
            let task = try loadTask(id)
            let old = task.details
            let details = try normalized(details)
            if completedAt != nil, task.progress != 100 { throw TaskerError.taskNotCompleted }
            let oldCreated = try task.createdAt.map { try Self.milliseconds($0) }
            let oldCompleted = try task.completedAt.map { try Self.milliseconds($0) }
            let created = try createdAt.map { try Self.milliseconds($0) } ?? oldCreated
            let completed = try completedAt.map { try Self.milliseconds($0) } ?? oldCompleted
            let comparisons = [
                ("title", old.title != details.title),
                ("due_at", old.dueAt != details.dueAt),
                ("notes", old.notes != details.notes),
                ("category_id", old.categoryID != details.categoryID),
                ("priority_id", old.priorityID != details.priorityID),
                ("created_at", oldCreated != created),
                ("completed_at", oldCompleted != completed)
            ]
            let changed = comparisons.filter { $0.1 }.map { $0.0 }
            guard !changed.isEmpty else { return }
            if old.priorityID != details.priorityID { try validatePriority(details.priorityID) }
            try db.run("""
                UPDATE tasks SET title = ?, notes = ?, due_at = ?, category_id = ?, priority_id = ?,
                                 created_at = ?, completed_at = ? WHERE id = ?
                """, values(details) + [created.map(SQLValue.integer) ?? .null,
                                        completed.map(SQLValue.integer) ?? .null, SQLValue(id)])
            try log(.updated, task: loadTask(id), changedFields: changed)
        }
    }

    public func setTaskPriority(id: UUID, priorityID: UUID?) throws -> TaskSnapshot {
        try write {
            let task = try loadTask(id)
            guard task.details.priorityID != priorityID else { return }
            try validatePriority(priorityID)
            try db.run("UPDATE tasks SET priority_id = ? WHERE id = ?", [SQLValue(priorityID), SQLValue(id)])
            try log(.updated, task: task, changedFields: ["priority_id"])
        }
    }

    public func setProgress(id: UUID, progress: Int) throws -> TaskSnapshot {
        guard (0...100).contains(progress) else { throw TaskerError.invalidProgress }
        return try write { _ = try updateProgress(id: id, to: .progress(progress)) }
    }

    public func updateTaskStatus(id: UUID, to update: TaskProgressUpdate) throws -> TaskRecord {
        try writeTransaction { try updateProgress(id: id, to: update) }
    }

    public func deleteTask(id: UUID) throws -> TaskSnapshot {
        try write {
            _ = try loadTask(id)
            try db.run("DELETE FROM tasks WHERE id = ?", [SQLValue(id)])
        }
    }

    public func reorder(_ ids: [UUID], scope: TaskScope, showCompleted: Bool,
                        groupedByPriority: Bool = false) throws -> TaskSnapshot {
        try write {
            let visible = try loadTasks(status: showCompleted ? .all : .open, scope: scope)
            guard ids.count == visible.count, Set(ids) == Set(visible.map(\.id)) else {
                throw TaskerError.invalidOrder
            }
            if groupedByPriority {
                let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
                guard zip(visible, ids).allSatisfy({ $0.details.priorityID == byID[$1]?.details.priorityID }) else {
                    throw TaskerError.invalidOrder
                }
            }
            for (task, id) in zip(visible, ids) where task.id != id {
                try db.run("UPDATE tasks SET position = ? WHERE id = ?", [.integer(task.position), SQLValue(id)])
            }
        }
    }

    public func savePriority(id: UUID?, name: String, colorHex: String) throws -> TaskSnapshot {
        try write {
            let priorities = try loadPriorities()
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw TaskerError.invalidPriorityName }
            guard !priorities.contains(where: { $0.id != id && $0.name == name }) else {
                throw TaskerError.duplicatePriority
            }
            let hexDigits = CharacterSet(charactersIn: "0123456789ABCDEFabcdef")
            guard colorHex.utf8.count == 6, colorHex.unicodeScalars.allSatisfy(hexDigits.contains) else {
                throw TaskerError.invalidPriorityColor
            }
            let fields: [SQLValue] = [.text(name), .text(colorHex.uppercased())]
            if let id {
                guard priorities.contains(where: { $0.id == id }) else { throw TaskerError.priorityNotFound }
                try db.run("UPDATE priorities SET name = ?, color_hex = ? WHERE id = ?", fields + [SQLValue(id)])
            } else {
                let position = (priorities.last?.position ?? -1) + 1
                try db.run("INSERT INTO priorities (id, name, color_hex, position) VALUES (?, ?, ?, ?)",
                           [SQLValue(UUID())] + fields + [.integer(position)])
            }
        }
    }

    public func movePriority(id: UUID, up: Bool) throws -> TaskSnapshot {
        try write {
            let priorities = try loadPriorities()
            guard let index = priorities.firstIndex(where: { $0.id == id }) else {
                throw TaskerError.priorityNotFound
            }
            let otherIndex = index + (up ? -1 : 1)
            guard priorities.indices.contains(otherIndex) else { return }
            let source = priorities[index]
            let destination = priorities[otherIndex]
            let update = "UPDATE priorities SET position = ? WHERE id = ?"
            try db.run(update, [.integer(destination.position), SQLValue(source.id)])
            try db.run(update, [.integer(source.position), SQLValue(destination.id)])
        }
    }

    public func deletePriority(id: UUID) throws -> TaskSnapshot {
        try write {
            try validatePriority(id)
            try db.run("DELETE FROM priorities WHERE id = ?", [SQLValue(id)])
        }
    }

    public func createCategory(name: String) throws -> TaskSnapshot {
        try write {
            let categories = try loadCategories()
            let name = try categoryName(name, among: categories)
            let palette = ["indigo", "teal", "amber", "pink", "blue", "purple"]
            let usage = Dictionary(grouping: categories, by: \.colorKey)
            let color = palette.min { (usage[$0]?.count ?? 0) < (usage[$1]?.count ?? 0) } ?? "indigo"
            try db.run("INSERT INTO categories (id, name, color_key) VALUES (?, ?, ?)",
                       [SQLValue(UUID()), .text(name), .text(color)])
        }
    }

    public func renameCategory(id: UUID, name: String) throws -> TaskSnapshot {
        try write {
            let categories = try loadCategories()
            guard categories.contains(where: { $0.id == id }) else { throw TaskerError.categoryNotFound }
            let name = try categoryName(name, among: categories.filter { $0.id != id })
            try db.run("UPDATE categories SET name = ? WHERE id = ?", [.text(name), SQLValue(id)])
        }
    }

    public func deleteCategory(id: UUID) throws -> TaskSnapshot {
        try write {
            guard try loadCategories().contains(where: { $0.id == id }) else { throw TaskerError.categoryNotFound }
            try db.run("DELETE FROM categories WHERE id = ?", [SQLValue(id)])
        }
    }

    private func read<T>(_ operation: () throws -> T) throws -> T {
        try queue.sync { try db.transaction(writing: false, operation) }
    }

    private func write(_ operation: () throws -> Void) throws -> TaskSnapshot {
        try writeTransaction {
            try operation()
            return try loadSnapshot()
        }
    }

    private func writeTransaction<T>(_ operation: () throws -> T) throws -> T {
        try queue.sync { try db.transaction(writing: true, operation) }
    }

    private func insertTask(_ details: TaskDetails) throws -> TaskRecord {
        let details = try normalized(details)
        if let categoryID = details.categoryID,
           try db.query("SELECT 1 FROM categories WHERE id = ?", [SQLValue(categoryID)],
                        decode: { $0.integer(0) }).isEmpty {
            throw TaskerError.categoryNotFound
        }
        try validatePriority(details.priorityID)
        let id = UUID()
        let timestamp = try Self.milliseconds(now(), rounding: .down)
        try db.run("""
            INSERT INTO tasks (id, title, notes, due_at, category_id, priority_id, progress, position, created_at)
            VALUES (?, ?, ?, ?, ?, ?, 0, (SELECT COALESCE(MAX(position) + 1, 0) FROM tasks), ?)
            """, [SQLValue(id)] + values(details) + [.integer(timestamp)])
        let task = try loadTask(id)
        try log(.created, task: task, timestamp: timestamp)
        return task
    }

    private func updateProgress(id: UUID, to update: TaskProgressUpdate) throws -> TaskRecord {
        let task = try loadTask(id)
        let progress: Int
        switch update {
        case .open: progress = task.progress == 100 ? 0 : task.progress
        case .completed: progress = 100
        case let .progress(value): progress = value
        }
        guard (0...100).contains(progress) else { throw TaskerError.invalidProgress }
        guard task.progress != progress else { return task }
        let timestamp = try Self.milliseconds(now(), rounding: .down)
        try db.run("UPDATE tasks SET progress = ?, completed_at = ? WHERE id = ?", [
            .integer(Int64(progress)), progress == 100 ? .integer(timestamp) : .null, SQLValue(id)
        ])
        try log(.progressChanged, task: task, before: task.progress, after: progress, timestamp: timestamp)
        return try loadTask(id)
    }

    private func loadSnapshot() throws -> TaskSnapshot {
        try TaskSnapshot(tasks: loadTasks(), categories: loadCategories(), priorities: loadPriorities())
    }

    private func loadPriorities() throws -> [TaskPriority] {
        if readOnly, try Self.version(db) == 1 { return [] }
        return try db.query("SELECT id, name, color_hex, position FROM priorities ORDER BY position, id") { row in
            guard let id = try row.uuid(0), let name = row.text(1), let color = row.text(2),
                  let position = row.integer(3) else {
                throw TaskerError.database("优先级数据不完整")
            }
            return TaskPriority(id: id, name: name, colorHex: color, position: position)
        }
    }

    private func validatePriority(_ id: UUID?) throws {
        if let id, try db.query("SELECT 1 FROM priorities WHERE id = ?", [SQLValue(id)],
                                decode: { $0.integer(0) }).isEmpty {
            throw TaskerError.priorityNotFound
        }
    }

    private func loadCategories() throws -> [Category] {
        try db.query("SELECT id, name, color_key FROM categories ORDER BY name, id") { row in
            guard let id = try row.uuid(0), let name = row.text(1), let color = row.text(2) else {
                throw TaskerError.database("分类数据不完整")
            }
            return Category(id: id, name: name, colorKey: color)
        }
    }

    private func loadTasks(status: TaskStatus = .all, scope: TaskScope = .all) throws -> [TaskRecord] {
        var sql = try taskQuery() + " WHERE 1"
        var args: [SQLValue] = []
        switch status {
        case .all: break
        case .open: sql += " AND t.progress < 100"
        case .completed: sql += " AND t.progress = 100"
        }
        Self.addScope(scope, column: "t.category_id", sql: &sql, args: &args)
        return try db.query(sql + " ORDER BY t.position, t.id", args, decode: Self.decodeTask)
    }

    private func loadTask(_ id: UUID) throws -> TaskRecord {
        let rows = try db.query(taskQuery() + " WHERE t.id = ?", [SQLValue(id)], decode: Self.decodeTask)
        guard let task = rows.first else { throw TaskerError.taskNotFound }
        return task
    }

    private func taskQuery() throws -> String {
        let version = try readOnly ? Self.version(db) : 3
        let priorityColumn = version == 1 ? "NULL" : "t.priority_id"
        let dateColumns = version < 3 ? Self.legacyTaskDates : "t.created_at, t.completed_at"
        return """
        SELECT t.id, t.title, t.notes, t.due_at, t.category_id, c.name, t.progress, t.position,
               \(dateColumns), \(priorityColumn)
        FROM tasks t LEFT JOIN categories c ON c.id = t.category_id
        """
    }

    private static func decodeTask(_ row: Statement) throws -> TaskRecord {
        guard let id = try row.uuid(0), let title = row.text(1), let notes = row.text(2),
              let progress = row.integer(6), let position = row.integer(7) else {
            throw TaskerError.database("任务数据不完整")
        }
        let dueAt = row.integer(3).map { Date(timeIntervalSince1970: Double($0)) }
        let details = TaskDetails(title: title, notes: notes, dueAt: dueAt, categoryID: try row.uuid(4),
                                  priorityID: try row.uuid(10))
        let createdAt = row.integer(8).map { Date(timeIntervalSince1970: Double($0) / 1_000) }
        let completedAt = row.integer(9).map { Date(timeIntervalSince1970: Double($0) / 1_000) }
        return TaskRecord(id: id, details: details, categoryName: row.text(5), progress: Int(progress),
                          position: position, createdAt: createdAt, completedAt: completedAt)
    }

    private static func addScope(_ scope: TaskScope, column: String, sql: inout String, args: inout [SQLValue]) {
        switch scope {
        case .all: break
        case .uncategorized: sql += " AND \(column) IS NULL"
        case let .category(id):
            sql += " AND \(column) = ?"
            args.append(SQLValue(id))
        }
    }

    private func normalized(_ details: TaskDetails) throws -> TaskDetails {
        var result = details
        result.title = details.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.title.isEmpty else { throw TaskerError.invalidTitle }
        result.dueAt = details.dueAt.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) }
        return result
    }

    private func values(_ details: TaskDetails) -> [SQLValue] {
        [.text(details.title), .text(details.notes),
         details.dueAt.map { .integer(Int64($0.timeIntervalSince1970)) } ?? .null,
         SQLValue(details.categoryID), SQLValue(details.priorityID)]
    }

    private func categoryName(_ name: String, among categories: [Category]) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "全部", trimmed != "未分类" else { throw TaskerError.invalidCategoryName }
        guard !categories.contains(where: { $0.name == trimmed }) else { throw TaskerError.duplicateCategory }
        return trimmed
    }

    private func log(_ kind: TaskEvent.Kind, task: TaskRecord, before: Int? = nil, after: Int? = nil,
                     changedFields: [String]? = nil, timestamp: Int64? = nil) throws {
        let fields = try changedFields.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        let occurredAt = try timestamp ?? Self.milliseconds(now(), rounding: .down)
        try db.run("""
            INSERT INTO task_events (task_id, occurred_at, kind, title, category_id, category_name,
                                     progress_before, progress_after, changed_fields)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [
                SQLValue(task.id), .integer(occurredAt),
                .text(kind.rawValue), .text(task.details.title), SQLValue(task.details.categoryID),
                task.categoryName.map(SQLValue.text) ?? .null,
                before.map { .integer(Int64($0)) } ?? .null, after.map { .integer(Int64($0)) } ?? .null,
                fields.map(SQLValue.text) ?? .null
            ])
    }

    private static func milliseconds(_ date: Date,
                                     rounding: FloatingPointRoundingRule = .toNearestOrAwayFromZero) throws -> Int64 {
        guard let value = Int64(exactly: (date.timeIntervalSince1970 * 1_000).rounded(rounding)) else {
            throw TaskerError.invalidTaskDate
        }
        return value
    }

    private static func version(_ db: SQLite) throws -> Int64 {
        guard let row = try db.query("PRAGMA user_version", decode: { $0.integer(0) }).first,
              let version = row else { throw TaskerError.database("无法读取版本") }
        return version
    }

    private static let schema = """
        CREATE TABLE categories (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL UNIQUE,
            color_key TEXT NOT NULL
        );
        CREATE TABLE tasks (
            id TEXT PRIMARY KEY NOT NULL,
            title TEXT NOT NULL,
            notes TEXT NOT NULL DEFAULT '',
            due_at INTEGER,
            category_id TEXT REFERENCES categories(id) ON DELETE SET NULL,
            progress INTEGER NOT NULL CHECK (typeof(progress) = 'integer' AND progress BETWEEN 0 AND 100),
            position INTEGER NOT NULL
        );
        CREATE TABLE task_events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
            occurred_at INTEGER NOT NULL,
            kind TEXT NOT NULL CHECK (kind IN ('created', 'updated', 'progress_changed')),
            title TEXT NOT NULL,
            category_id TEXT,
            category_name TEXT,
            progress_before INTEGER,
            progress_after INTEGER,
            changed_fields TEXT
        );
        CREATE INDEX tasks_position ON tasks(position);
        CREATE INDEX tasks_category ON tasks(category_id);
        CREATE INDEX events_time ON task_events(occurred_at, id);
        CREATE INDEX events_task ON task_events(task_id);
        PRAGMA user_version = 1;
        """

    private static let priorityMigration = """
        CREATE TABLE priorities (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL UNIQUE,
            color_hex TEXT NOT NULL,
            position INTEGER NOT NULL
        );
        INSERT INTO priorities (id, name, color_hex, position) VALUES
            ('62A844F1-3420-43CA-A99C-132A5B1C6A09', '高', 'D83A46', 0),
            ('251129B9-D142-4811-B691-033111D65CA9', '中', 'B66A14', 1),
            ('6D0283E5-8950-4ADF-96C4-F39BC4C55E82', '低', '227D69', 2);
        ALTER TABLE tasks ADD COLUMN priority_id TEXT REFERENCES priorities(id) ON DELETE SET NULL;
        CREATE INDEX tasks_priority ON tasks(priority_id);
        PRAGMA user_version = 2;
        """

    private static let legacyTaskDates = """
        (SELECT e.occurred_at FROM task_events e
         WHERE e.task_id = t.id AND e.kind = 'created' ORDER BY e.id LIMIT 1),
        CASE WHEN t.progress = 100 THEN
            (SELECT e.occurred_at FROM task_events e
             WHERE e.task_id = t.id AND e.kind = 'progress_changed' AND e.progress_after = 100
             ORDER BY e.id DESC LIMIT 1)
        END
        """

    private static let taskDatesMigration = """
        ALTER TABLE tasks ADD COLUMN created_at INTEGER;
        ALTER TABLE tasks ADD COLUMN completed_at INTEGER;
        UPDATE tasks AS t SET (created_at, completed_at) = (\(legacyTaskDates));
        PRAGMA user_version = 3;
        """
}
