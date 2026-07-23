import Foundation

struct VoiceMemoFolderMember: Equatable {
    let recordingIdentifier: String
    let displayName: String?
}

protocol VoiceMemoFolderMetadataProviding {
    func members(inFolderNamed folderName: String) throws -> [VoiceMemoFolderMember]
}

struct VoiceMemoFolderMetadataStore: VoiceMemoFolderMetadataProviding {
    private let storageRoot: URL
    private let fileManager: FileManager

    init(storageRoot: URL, fileManager: FileManager = .default) {
        self.storageRoot = storageRoot.standardizedFileURL
        self.fileManager = fileManager
    }

    func members(inFolderNamed folderName: String) throws -> [VoiceMemoFolderMember] {
        let profile = try resolveProfile()
        let database = try SQLiteReadOnlyDatabase(url: profile.databaseURL)
        let folderRows = try database.query(
            "SELECT \(quoted(profile.folderJoinColumn)) AS join_value "
                + "FROM \(quoted(profile.folderTable)) "
                + "WHERE \(quoted(profile.folderNameColumn)) = ?",
            bindings: [.text(folderName)]
        )
        let lookupValues = folderRows.compactMap { row -> SQLiteValue? in
            guard let value = row["join_value"], value != .null else { return nil }
            return value
        }
        guard !lookupValues.isEmpty else { throw VoiceMemoMetadataError.folderNotFound }
        guard lookupValues.count == 1 else { throw VoiceMemoMetadataError.ambiguousFolder }

        var conditions = "\(quoted(profile.recordingFolderColumn)) = ?"
        if let deletionColumn = profile.recordingDeletionColumn {
            conditions += " AND IFNULL(\(quoted(deletionColumn)), 0) = 0"
        }
        let displaySelection = profile.recordingDisplayNameColumn.map {
            ", \(quoted($0)) AS display_name"
        } ?? ""
        let rows = try database.query(
            "SELECT \(quoted(profile.recordingIdentifierColumn)) AS recording_identifier"
                + displaySelection
                + " FROM \(quoted(profile.recordingTable)) WHERE \(conditions)",
            bindings: [lookupValues[0]]
        )

        return rows.compactMap { row in
            guard case .text(let identifier) = row["recording_identifier"],
                  !identifier.isEmpty else {
                return nil
            }
            let displayName: String?
            if case .text(let value) = row["display_name"] {
                displayName = value
            } else {
                displayName = nil
            }
            return VoiceMemoFolderMember(
                recordingIdentifier: identifier,
                displayName: displayName
            )
        }
    }

    private func resolveProfile() throws -> VoiceMemoFolderSchemaProfile {
        let report = try VoiceMemoSchemaInspector(
            storageURL: storageRoot,
            fileManager: fileManager
        ).inspect()
        let profiles = report.databases.compactMap { schema -> VoiceMemoFolderSchemaProfile? in
            guard let profile = VoiceMemoFolderSchemaProfile(schema: schema) else { return nil }
            return profile.withDatabaseURL(
                storageRoot.appendingPathComponent(schema.relativePath).standardizedFileURL
            )
        }
        guard !profiles.isEmpty else {
            throw VoiceMemoMetadataError.unsupportedFolderSchema
        }
        if let cloudRecordings = profiles.first(where: {
            $0.databaseURL.lastPathComponent.caseInsensitiveCompare("CloudRecordings.db")
                == .orderedSame
        }) {
            return cloudRecordings
        }
        guard profiles.count == 1 else {
            throw VoiceMemoMetadataError.unsupportedFolderSchema
        }
        return profiles[0]
    }

    private func quoted(_ identifier: String) -> String {
        "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}

private struct VoiceMemoFolderSchemaProfile {
    var databaseURL = URL(fileURLWithPath: "/")
    let folderTable: String
    let folderNameColumn: String
    let folderJoinColumn: String
    let recordingTable: String
    let recordingFolderColumn: String
    let recordingIdentifierColumn: String
    let recordingDisplayNameColumn: String?
    let recordingDeletionColumn: String?

    init?(schema: VoiceMemoDatabaseSchema) {
        let tables = schema.tables.filter { $0.kind.caseInsensitiveCompare("table") == .orderedSame }
        guard let folder = Self.preferredTable(
            in: tables,
            exactName: "ZCLOUDRECORDINGFOLDER",
            nameContains: "FOLDER"
        ),
        let recording = Self.preferredTable(
            in: tables.filter { $0.name.caseInsensitiveCompare(folder.name) != .orderedSame },
            exactName: "ZCLOUDRECORDING",
            nameContains: "RECORDING"
        ),
        let folderName = Self.preferredColumn(
            in: folder,
            names: [
                "ZNAME",
                "ZCUSTOMLABEL",
                "ZTITLE",
                "ZENCRYPTEDNAME",
                "NAME",
                "TITLE"
            ]
        ),
        let recordingIdentifier = Self.preferredColumn(
            in: recording,
            names: [
                "ZPATH",
                "ZUNIQUEID",
                "ZUUID",
                "ZIDENTIFIER",
                "PATH",
                "UNIQUEID",
                "UUID",
                "IDENTIFIER"
            ]
        ) else {
            return nil
        }

        let explicitForeignKey = recording.foreignKeys.first {
            $0.destinationTable.caseInsensitiveCompare(folder.name) == .orderedSame
        }
        let relationColumn = explicitForeignKey?.fromColumn
            ?? Self.preferredColumn(
                in: recording,
                names: ["ZFOLDER", "ZUSERFOLDER", "ZFOLDERID", "ZFOLDERUUID", "FOLDERID"]
            )
        guard let relationColumn else { return nil }

        let foreignKeyTarget = explicitForeignKey?.destinationColumn
        let folderJoinColumn = foreignKeyTarget.flatMap { target in
            folder.columns.first {
                $0.name.caseInsensitiveCompare(target) == .orderedSame
            }?.name
        } ?? Self.preferredFolderJoinColumn(
            folder: folder,
            recording: recording,
            relation: relationColumn
        )
        guard let folderJoinColumn else { return nil }

        self.folderTable = folder.name
        self.folderNameColumn = folderName
        self.folderJoinColumn = folderJoinColumn
        self.recordingTable = recording.name
        self.recordingFolderColumn = relationColumn
        self.recordingIdentifierColumn = recordingIdentifier
        self.recordingDisplayNameColumn = Self.preferredColumn(
            in: recording,
            names: ["ZCUSTOMLABEL", "ZNAME", "ZTITLE", "CUSTOMLABEL", "NAME", "TITLE"]
        )
        self.recordingDeletionColumn = Self.preferredColumn(
            in: recording,
            names: ["ZDELETED", "ZMARKEDFORDELETION", "ZTRASHED", "DELETED"]
        )
    }

    func withDatabaseURL(_ url: URL) -> Self {
        var copy = self
        copy.databaseURL = url
        return copy
    }

    private static func preferredTable(
        in tables: [VoiceMemoTableSchema],
        exactName: String,
        nameContains token: String
    ) -> VoiceMemoTableSchema? {
        tables.first { $0.name.caseInsensitiveCompare(exactName) == .orderedSame }
            ?? tables.first { $0.name.uppercased().contains(token) }
    }

    private static func preferredColumn(
        in table: VoiceMemoTableSchema,
        names: [String]
    ) -> String? {
        for name in names {
            if let column = table.columns.first(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) {
                return column.name
            }
        }
        return nil
    }

    private static func preferredFolderJoinColumn(
        folder: VoiceMemoTableSchema,
        recording: VoiceMemoTableSchema,
        relation: String
    ) -> String? {
        let relationType = recording.columns.first {
            $0.name.caseInsensitiveCompare(relation) == .orderedSame
        }?.declaredType.uppercased() ?? ""
        if relationType.contains("CHAR") || relationType.contains("TEXT") {
            return preferredColumn(
                in: folder,
                names: ["ZIDENTIFIER", "ZUUID", "IDENTIFIER", "UUID"]
            )
        }
        return folder.columns.first(where: \.isPrimaryKey)?.name
            ?? preferredColumn(in: folder, names: ["Z_PK", "ID"])
    }
}
