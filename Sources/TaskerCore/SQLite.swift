import Foundation
import SQLite3

enum SQLValue {
    case null
    case integer(Int64)
    case text(String)

    init(_ id: UUID?) {
        self = id.map { .text($0.uuidString) } ?? .null
    }
}

final class SQLite {
    private let handle: OpaquePointer

    init(url: URL, readOnly: Bool) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        var db: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &db, flags, nil)
        guard result == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            sqlite3_close(db)
            throw TaskerError.database(message)
        }
        handle = db
        guard sqlite3_busy_timeout(handle, 750) == SQLITE_OK else { throw error }
    }

    deinit { sqlite3_close(handle) }

    private var error: TaskerError {
        .database(String(cString: sqlite3_errmsg(handle)))
    }

    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error }
    }

    func run(_ sql: String, _ arguments: [SQLValue] = []) throws {
        try withStatement(sql, arguments) { statement in
            guard sqlite3_step(statement.handle) == SQLITE_DONE else { throw error }
        }
    }

    func query<T>(_ sql: String, _ arguments: [SQLValue] = [], decode: (Statement) throws -> T) throws -> [T] {
        try withStatement(sql, arguments) { statement in
            var rows: [T] = []
            var result = sqlite3_step(statement.handle)
            while result == SQLITE_ROW {
                rows.append(try decode(statement))
                result = sqlite3_step(statement.handle)
            }
            guard result == SQLITE_DONE else { throw error }
            return rows
        }
    }

    func transaction<T>(writing: Bool, _ operation: () throws -> T) throws -> T {
        try script(writing ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let result = try operation()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    private func withStatement<T>(_ sql: String, _ arguments: [SQLValue], _ body: (Statement) throws -> T) throws -> T {
        var handle: OpaquePointer?
        guard sqlite3_prepare_v2(self.handle, sql, -1, &handle, nil) == SQLITE_OK, let handle else {
            throw error
        }
        defer { sqlite3_finalize(handle) }
        for (offset, argument) in arguments.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch argument {
            case .null:
                result = sqlite3_bind_null(handle, index)
            case let .integer(value):
                result = sqlite3_bind_int64(handle, index, value)
            case let .text(value):
                result = value.withCString {
                    sqlite3_bind_text64(handle, index, $0, UInt64(value.utf8.count), Self.transient, UInt8(SQLITE_UTF8))
                }
            }
            guard result == SQLITE_OK else { throw error }
        }
        return try body(Statement(handle: handle))
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}

struct Statement {
    let handle: OpaquePointer

    func integer(_ column: Int32) -> Int64? {
        guard sqlite3_column_type(handle, column) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(handle, column)
    }

    func text(_ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(handle, column) else { return nil }
        let bytes = UnsafeBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(handle, column)))
        return String(decoding: bytes, as: UTF8.self)
    }

    func uuid(_ column: Int32) throws -> UUID? {
        guard let value = text(column) else { return nil }
        guard let id = UUID(uuidString: value) else { throw TaskerError.database("UUID 无效") }
        return id
    }
}
