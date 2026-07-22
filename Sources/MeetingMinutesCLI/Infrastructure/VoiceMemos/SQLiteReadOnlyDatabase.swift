import CSQLite
import Foundation

enum SQLiteValue: Equatable {
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
    case null
}

final class SQLiteReadOnlyDatabase {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_URI
        let result = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard result == SQLITE_OK, handle != nil else {
            let message = handle.flatMap { sqlite3_errmsg($0) }.map(String.init(cString:))
                ?? "unknown"
            sqlite3_close(handle)
            handle = nil
            throw VoiceMemoMetadataError.databaseUnreadable(message)
        }
        sqlite3_busy_timeout(handle, 1_000)
        try execute("PRAGMA query_only = ON")
    }

    deinit {
        sqlite3_close(handle)
    }

    func query(
        _ sql: String,
        bindings: [SQLiteValue] = []
    ) throws -> [[String: SQLiteValue]] {
        guard let handle else {
            throw VoiceMemoMetadataError.databaseUnreadable("closed")
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw VoiceMemoMetadataError.databaseUnreadable(errorMessage(handle))
        }
        defer { sqlite3_finalize(statement) }
        try bind(bindings, to: statement, handle: handle)

        var rows: [[String: SQLiteValue]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                var row: [String: SQLiteValue] = [:]
                for index in 0..<sqlite3_column_count(statement) {
                    guard let namePointer = sqlite3_column_name(statement, index) else { continue }
                    row[String(cString: namePointer)] = value(statement, index: index)
                }
                rows.append(row)
            case SQLITE_DONE:
                return rows
            default:
                throw VoiceMemoMetadataError.databaseUnreadable(errorMessage(handle))
            }
        }
    }

    private func bind(
        _ values: [SQLiteValue],
        to statement: OpaquePointer,
        handle: OpaquePointer
    ) throws {
        guard values.count == sqlite3_bind_parameter_count(statement) else {
            throw VoiceMemoMetadataError.databaseUnreadable("binding count mismatch")
        }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .integer(let value):
                result = sqlite3_bind_int64(statement, index, value)
            case .real(let value):
                result = sqlite3_bind_double(statement, index, value)
            case .text(let value):
                result = value.withCString {
                    sqlite3_bind_text(statement, index, $0, -1, biv_sqlite_transient())
                }
            case .blob(let value):
                result = value.withUnsafeBytes { bytes in
                    sqlite3_bind_blob(
                        statement,
                        index,
                        bytes.baseAddress,
                        Int32(bytes.count),
                        biv_sqlite_transient()
                    )
                }
            case .null:
                result = sqlite3_bind_null(statement, index)
            }
            guard result == SQLITE_OK else {
                throw VoiceMemoMetadataError.databaseUnreadable(errorMessage(handle))
            }
        }
    }

    private func execute(_ sql: String) throws {
        guard let handle else {
            throw VoiceMemoMetadataError.databaseUnreadable("closed")
        }
        var errorPointer: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &errorPointer) == SQLITE_OK else {
            let message = errorPointer.map { String(cString: $0) } ?? errorMessage(handle)
            sqlite3_free(errorPointer)
            throw VoiceMemoMetadataError.databaseUnreadable(message)
        }
    }

    private func value(_ statement: OpaquePointer, index: Int32) -> SQLiteValue {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            guard let pointer = sqlite3_column_text(statement, index) else { return .null }
            return .text(String(cString: pointer))
        case SQLITE_BLOB:
            let length = Int(sqlite3_column_bytes(statement, index))
            guard length > 0, let pointer = sqlite3_column_blob(statement, index) else {
                return .blob(Data())
            }
            return .blob(Data(bytes: pointer, count: length))
        default:
            return .null
        }
    }

    private func errorMessage(_ handle: OpaquePointer) -> String {
        String(cString: sqlite3_errmsg(handle))
    }
}
