import Foundation

enum VoiceMemoMetadataError: LocalizedError {
    case storageUnavailable
    case permissionDenied
    case noDatabaseFound
    case databaseUnreadable(String)
    case unsupportedFolderSchema
    case folderNotFound
    case ambiguousFolder

    var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return "Voice Memos 저장소를 찾을 수 없습니다."
        case .permissionDenied:
            return "Voice Memos 저장소 접근 권한이 없습니다. Full Disk Access를 확인하세요."
        case .noDatabaseFound:
            return "Voice Memos 메타데이터 DB를 찾을 수 없습니다."
        case .databaseUnreadable:
            return "Voice Memos 메타데이터 DB 스키마를 읽을 수 없습니다."
        case .unsupportedFolderSchema:
            return "현재 macOS의 Voice Memos 폴더 메타데이터 형식을 지원하지 않습니다. 스키마 진단이 필요합니다."
        case .folderNotFound:
            return "설정한 Voice Memos 폴더를 찾을 수 없습니다. 폴더 이름을 확인하세요."
        case .ambiguousFolder:
            return "같은 이름의 Voice Memos 폴더가 여러 개입니다. 폴더 이름을 고유하게 변경하세요."
        }
    }
}

struct VoiceMemoSchemaReport: Codable, Equatable {
    let schemaVersion: Int
    let generatedAt: Date
    let storageName: String
    let databases: [VoiceMemoDatabaseSchema]
}

struct VoiceMemoDatabaseSchema: Codable, Equatable {
    let relativePath: String
    let schemaFingerprint: String
    let tables: [VoiceMemoTableSchema]
}

struct VoiceMemoTableSchema: Codable, Equatable {
    let name: String
    let kind: String
    let columns: [VoiceMemoColumnSchema]
    let foreignKeys: [VoiceMemoForeignKeySchema]
}

struct VoiceMemoColumnSchema: Codable, Equatable {
    let ordinal: Int
    let name: String
    let declaredType: String
    let isRequired: Bool
    let isPrimaryKey: Bool
}

struct VoiceMemoForeignKeySchema: Codable, Equatable {
    let fromColumn: String
    let destinationTable: String
    let destinationColumn: String
}

struct VoiceMemoStorageLocator {
    static func defaultURL(fileManager: FileManager = .default) -> URL {
        fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Group Containers", isDirectory: true)
            .appendingPathComponent("group.com.apple.VoiceMemos.shared", isDirectory: true)
    }
}

struct VoiceMemoSchemaInspector {
    private let storageURL: URL
    private let fileManager: FileManager
    private let hasher = SHA256Hasher()

    init(storageURL: URL, fileManager: FileManager = .default) {
        self.storageURL = storageURL.standardizedFileURL
        self.fileManager = fileManager
    }

    func inspect(now: Date = Date()) throws -> VoiceMemoSchemaReport {
        do {
            let values = try storageURL.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else {
                throw VoiceMemoMetadataError.storageUnavailable
            }
        } catch let error as VoiceMemoMetadataError {
            throw error
        } catch where FileSystemErrorClassifier.isPermissionDenied(error) {
            throw VoiceMemoMetadataError.permissionDenied
        } catch {
            throw VoiceMemoMetadataError.storageUnavailable
        }

        let candidates = try databaseCandidates()
        guard !candidates.isEmpty else { throw VoiceMemoMetadataError.noDatabaseFound }
        let schemas = try candidates.map(inspectDatabase)
        return VoiceMemoSchemaReport(
            schemaVersion: 1,
            generatedAt: now,
            storageName: storageURL.lastPathComponent,
            databases: schemas
        )
    }

    private func databaseCandidates() throws -> [URL] {
        var enumerationError: Error?
        guard let enumerator = fileManager.enumerator(
            at: storageURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in
                enumerationError = error
                return false
            }
        ) else {
            throw VoiceMemoMetadataError.storageUnavailable
        }

        var urls: [URL] = []
        let extensions = Set(["db", "sqlite", "sqlite3"])
        for case let url as URL in enumerator where extensions.contains(url.pathExtension.lowercased()) {
            do {
                let values = try url.resourceValues(forKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ])
                if values.isRegularFile == true, values.isSymbolicLink != true {
                    urls.append(url)
                }
            } catch where FileSystemErrorClassifier.isMissingFile(error) {
                continue
            } catch where FileSystemErrorClassifier.isPermissionDenied(error) {
                throw VoiceMemoMetadataError.permissionDenied
            }
        }
        if let enumerationError {
            if FileSystemErrorClassifier.isPermissionDenied(enumerationError) {
                throw VoiceMemoMetadataError.permissionDenied
            }
            throw VoiceMemoMetadataError.storageUnavailable
        }
        return urls.sorted { relativePath(for: $0) < relativePath(for: $1) }
    }

    private func inspectDatabase(_ url: URL) throws -> VoiceMemoDatabaseSchema {
        let database = try SQLiteReadOnlyDatabase(url: url)
        let objects = try database.query(
            "SELECT name, type FROM sqlite_master "
                + "WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite_%' "
                + "ORDER BY type, name"
        )
        let tables = try objects.compactMap { row -> VoiceMemoTableSchema? in
            guard case .text(let name) = row["name"],
                  case .text(let kind) = row["type"] else { return nil }
            let columns = try inspectColumns(name, database: database)
            let foreignKeys = try inspectForeignKeys(name, database: database)
            return VoiceMemoTableSchema(
                name: name,
                kind: kind,
                columns: columns,
                foreignKeys: foreignKeys
            )
        }
        let fingerprintData = try JSONEncoder.sorted.encode(tables)
        return VoiceMemoDatabaseSchema(
            relativePath: relativePath(for: url),
            schemaFingerprint: hasher.hash(data: fingerprintData),
            tables: tables
        )
    }

    private func inspectColumns(
        _ table: String,
        database: SQLiteReadOnlyDatabase
    ) throws -> [VoiceMemoColumnSchema] {
        try database.query("PRAGMA table_info(\(quotedIdentifier(table)))").compactMap { row in
            guard case .integer(let ordinal) = row["cid"],
                  case .text(let name) = row["name"] else { return nil }
            let declaredType: String
            if case .text(let type) = row["type"] { declaredType = type } else { declaredType = "" }
            let required = row["notnull"] == .integer(1)
            let primaryKey = row["pk"] == .integer(1)
            return VoiceMemoColumnSchema(
                ordinal: Int(ordinal),
                name: name,
                declaredType: declaredType,
                isRequired: required,
                isPrimaryKey: primaryKey
            )
        }
    }

    private func inspectForeignKeys(
        _ table: String,
        database: SQLiteReadOnlyDatabase
    ) throws -> [VoiceMemoForeignKeySchema] {
        try database.query("PRAGMA foreign_key_list(\(quotedIdentifier(table)))").compactMap { row in
            guard case .text(let from) = row["from"],
                  case .text(let destinationTable) = row["table"] else { return nil }
            let destinationColumn: String
            if case .text(let value) = row["to"] { destinationColumn = value } else { destinationColumn = "" }
            return VoiceMemoForeignKeySchema(
                fromColumn: from,
                destinationTable: destinationTable,
                destinationColumn: destinationColumn
            )
        }
        .sorted { ($0.fromColumn, $0.destinationTable) < ($1.fromColumn, $1.destinationTable) }
    }

    private func quotedIdentifier(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private func relativePath(for url: URL) -> String {
        let root = storageURL.path.hasSuffix("/") ? storageURL.path : storageURL.path + "/"
        guard url.path.hasPrefix(root) else { return url.lastPathComponent }
        return String(url.path.dropFirst(root.count))
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
