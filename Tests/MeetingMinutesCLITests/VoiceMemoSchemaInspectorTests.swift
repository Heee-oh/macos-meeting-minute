import CSQLite
import Foundation
import XCTest
@testable import MeetingMinutesCLI

final class VoiceMemoSchemaInspectorTests: XCTestCase {
    func testSchemaReportContainsStructureButNeverRowValues() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let databaseURL = root.appendingPathComponent("CloudRecordings.db")
        try createFixtureDatabase(at: databaseURL)

        let report = try VoiceMemoSchemaInspector(storageURL: root).inspect(
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )

        XCTAssertEqual(report.databases.count, 1)
        XCTAssertEqual(report.databases[0].relativePath, "CloudRecordings.db")
        XCTAssertEqual(report.databases[0].schemaFingerprint.count, 64)
        XCTAssertEqual(
            report.databases[0].tables.map(\.name),
            ["ZCLOUDRECORDING", "ZCLOUDRECORDINGFOLDER"]
        )
        let encoded = try JSONEncoder().encode(report)
        let output = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertFalse(output.contains("Private Meeting"))
        XCTAssertFalse(output.contains("meeting-folder-id"))
    }

    private func createFixtureDatabase(at url: URL) throws {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        guard let database else { return XCTFail("SQLite fixture를 열 수 없습니다.") }
        defer { sqlite3_close(database) }

        let sql = """
        CREATE TABLE ZCLOUDRECORDINGFOLDER (
            Z_PK INTEGER PRIMARY KEY,
            ZIDENTIFIER TEXT NOT NULL,
            ZNAME TEXT NOT NULL
        );
        CREATE TABLE ZCLOUDRECORDING (
            Z_PK INTEGER PRIMARY KEY,
            ZFOLDER INTEGER,
            ZUNIQUEID TEXT NOT NULL,
            FOREIGN KEY(ZFOLDER) REFERENCES ZCLOUDRECORDINGFOLDER(Z_PK)
        );
        INSERT INTO ZCLOUDRECORDINGFOLDER VALUES (1, 'meeting-folder-id', 'Private Meeting');
        """
        var errorPointer: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(database, sql, nil, nil, &errorPointer)
        if let errorPointer {
            defer { sqlite3_free(errorPointer) }
            XCTFail(String(cString: errorPointer))
        }
        XCTAssertEqual(result, SQLITE_OK)
    }
}
