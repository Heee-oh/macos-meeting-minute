import CSQLite
import Foundation
import XCTest
@testable import MeetingMinutesCLI

final class VoiceMemoFolderMetadataStoreTests: XCTestCase {
    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryRoot,
            withIntermediateDirectories: true
        )
        try createFixtureDatabase(
            at: temporaryRoot.appendingPathComponent("CloudRecordings.db")
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    func testReturnsOnlyMembersOfNamedFolder() throws {
        let members = try VoiceMemoFolderMetadataStore(storageRoot: temporaryRoot)
            .members(inFolderNamed: "회의록")

        XCTAssertEqual(members, [
            VoiceMemoFolderMember(
                recordingIdentifier: "MEETING-UUID",
                displayName: "주간 회의"
            )
        ])
    }

    func testFolderNameUsesBoundParameterAndFailsClosed() {
        XCTAssertThrowsError(
            try VoiceMemoFolderMetadataStore(storageRoot: temporaryRoot)
                .members(inFolderNamed: "회의록' OR 1=1 --")
        ) { error in
            guard case VoiceMemoMetadataError.folderNotFound = error else {
                return XCTFail("폴더 없음 오류여야 합니다: \(error)")
            }
        }
    }

    func testScopedScannerExcludesRecordingsOutsideFolderAndKeepsDisplayName() throws {
        let meeting = candidate(identifier: "MEETING-UUID", inode: "meeting-inode")
        let privateRecording = candidate(identifier: "PRIVATE-UUID", inode: "private-inode")
        let base = FolderScannerStub(candidates: [meeting, privateRecording])
        let scanner = FolderScopedVoiceMemoScanner(
            base: base,
            metadata: VoiceMemoFolderMetadataStore(storageRoot: temporaryRoot),
            folderName: "회의록"
        )

        let candidates = try scanner.scan()

        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.fileIdentifier, "meeting-inode")
        XCTAssertEqual(candidates.first?.displayName, "주간 회의")
        XCTAssertEqual(try scanner.baselineScan().count, 2)
    }

    private func candidate(identifier: String, inode: String) -> VoiceMemoCandidate {
        VoiceMemoCandidate(
            relativePath: "\(identifier).m4a",
            url: temporaryRoot.appendingPathComponent("\(identifier).m4a"),
            fileIdentifier: inode,
            snapshot: FileSnapshot(
                size: 100,
                modificationDate: Date(timeIntervalSince1970: 1_700_000_000)
            )
        )
    }

    private func createFixtureDatabase(at url: URL) throws {
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            return XCTFail("SQLite fixture를 열 수 없습니다.")
        }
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
            ZCUSTOMLABEL TEXT,
            ZDELETED INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY(ZFOLDER) REFERENCES ZCLOUDRECORDINGFOLDER(Z_PK)
        );
        INSERT INTO ZCLOUDRECORDINGFOLDER VALUES (1, 'meeting-folder-id', '회의록');
        INSERT INTO ZCLOUDRECORDINGFOLDER VALUES (2, 'private-folder-id', '개인');
        INSERT INTO ZCLOUDRECORDING VALUES (1, 1, 'MEETING-UUID', '주간 회의', 0);
        INSERT INTO ZCLOUDRECORDING VALUES (2, 2, 'PRIVATE-UUID', '사적인 녹음', 0);
        INSERT INTO ZCLOUDRECORDING VALUES (3, 1, 'DELETED-UUID', '삭제됨', 1);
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

private final class FolderScannerStub: VoiceMemoScanning {
    let candidates: [VoiceMemoCandidate]

    init(candidates: [VoiceMemoCandidate]) {
        self.candidates = candidates
    }

    func scan() throws -> [VoiceMemoCandidate] {
        candidates
    }

    func snapshot(for url: URL) throws -> FileSnapshot {
        guard let candidate = candidates.first(where: { $0.url == url }) else {
            throw CollectorError.recordingNotReady
        }
        return candidate.snapshot
    }
}
