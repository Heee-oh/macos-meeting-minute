import Foundation
import XCTest
@testable import MeetingMinutesCLI

final class MeetingMinutesTests: XCTestCase {
    func testPrivateRecordingIsSanitized() throws {
        let input = MeetingMinutes(
            shouldCreateMinutes: false,
            classification: .nonWorkPrivate,
            workCategories: [.backend],
            skipReason: "민감한 개인 대화 내용",
            summary: "저장되면 안 되는 사적 요약",
            keyDiscussionPoints: ["사적 내용"],
            decisions: ["사적 결정"],
            actionItems: [],
            deadlines: [],
            unresolvedIssues: ["사적 문제"],
            followUpItems: ["사적 확인"]
        )

        let output = input.privacySanitized()

        XCTAssertFalse(output.shouldCreateMinutes)
        XCTAssertEqual(output.classification, .nonWorkPrivate)
        XCTAssertTrue(output.workCategories.isEmpty)
        XCTAssertEqual(output.summary, "")
        XCTAssertTrue(output.keyDiscussionPoints.isEmpty)
        XCTAssertTrue(output.decisions.isEmpty)
        XCTAssertTrue(output.unresolvedIssues.isEmpty)
        XCTAssertFalse(output.skipReason?.contains("민감") == true)
    }

    func testMixedRecordingRetainsOnlyProvidedWorkResult() throws {
        let input = MeetingMinutes(
            shouldCreateMinutes: true,
            classification: .mixedWorkAndPrivate,
            workCategories: [.backend, .backend, .productPlanning],
            skipReason: "무시",
            summary: "  API 일정 논의  ",
            keyDiscussionPoints: [" 인증 구조 ", ""],
            decisions: [],
            actionItems: [],
            deadlines: [],
            unresolvedIssues: [],
            followUpItems: []
        )

        let output = input.privacySanitized()

        XCTAssertTrue(output.shouldCreateMinutes)
        XCTAssertEqual(output.summary, "API 일정 논의")
        XCTAssertEqual(output.keyDiscussionPoints, ["인증 구조"])
        XCTAssertEqual(output.workCategories, [.backend, .productPlanning])
        XCTAssertNil(output.skipReason)
        XCTAssertNoThrow(try output.validate())
    }
}
