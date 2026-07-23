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

    func testWorkResultCapsGeneratedCollectionsAtOneHundredItems() throws {
        let strings = (0..<120).map { "항목 \($0)" }
        let actionItems = (0..<120).map {
            ActionItem(assignee: "담당자 \($0)", task: "작업 \($0)", deadline: nil)
        }
        let deadlines = (0..<120).map {
            Deadline(
                subject: "일정 \($0)",
                owner: nil,
                normalizedDate: nil,
                originalExpression: "추후"
            )
        }
        let input = MeetingMinutes(
            shouldCreateMinutes: true,
            classification: .workMeeting,
            workCategories: [.development],
            skipReason: nil,
            summary: "업무 회의",
            keyDiscussionPoints: strings,
            decisions: strings,
            actionItems: actionItems,
            deadlines: deadlines,
            unresolvedIssues: strings,
            followUpItems: strings
        )

        let output = input.privacySanitized()

        XCTAssertEqual(output.keyDiscussionPoints.count, 100)
        XCTAssertEqual(output.decisions.count, 100)
        XCTAssertEqual(output.actionItems.count, 100)
        XCTAssertEqual(output.deadlines.count, 100)
        XCTAssertEqual(output.unresolvedIssues.count, 100)
        XCTAssertEqual(output.followUpItems.count, 100)
        XCTAssertEqual(output.keyDiscussionPoints.last, "항목 99")
    }

    func testGeminiSchemaOmitsUnsupportedMaxItemsConstraints() throws {
        let data = try JSONEncoder().encode(GeminiClient.minutesSchema)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertFalse(json.contains("\"maxItems\""))
        XCTAssertTrue(json.contains("\"additionalProperties\""))
    }
}
