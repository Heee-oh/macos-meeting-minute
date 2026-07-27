import Foundation
import MeetingMinutesIPC
import XCTest
@testable import MeetingMinutesCLI

final class NotionPageBuilderTests: XCTestCase {
    func testPrivateRecordingCannotBuildNotionPage() {
        let minutes = MeetingMinutes(
            shouldCreateMinutes: false,
            classification: .nonWorkPrivate,
            workCategories: [],
            skipReason: "업무 내용 없음",
            summary: "",
            keyDiscussionPoints: [],
            decisions: [],
            actionItems: [],
            deadlines: [],
            unresolvedIssues: [],
            followUpItems: []
        )
        let builder = NotionPageBuilder(
            titleProperty: "Name",
            sourceHashProperty: "Source Hash"
        )

        XCTAssertThrowsError(
            try builder.build(
                dataSourceID: String(repeating: "a", count: 32),
                title: "제목",
                contentHash: String(repeating: "b", count: 64),
                minutes: minutes
            )
        )
    }

    func testWorkPageStaysWithinNotionLimits() throws {
        let minutes = MeetingMinutes(
            shouldCreateMinutes: true,
            classification: .workMeeting,
            workCategories: [.backend],
            skipReason: nil,
            summary: "인증 API 구조를 논의했습니다.",
            topicDiscussions: [
                TopicDiscussion(
                    topic: "토큰 만료 정책",
                    timeRange: "00:05:00~00:18:00",
                    background: "보안성과 사용자 편의의 균형이 필요했습니다.",
                    discussionFlow: [
                        "30분 만료안을 제안했습니다.",
                        "잦은 재인증 우려가 제기됐습니다."
                    ],
                    viewpoints: [
                        "보안 관점에서는 짧은 만료 시간이 필요하다는 의견",
                        "사용성 관점에서는 갱신 정책이 필요하다는 의견"
                    ],
                    conclusion: "액세스 토큰은 30분으로 정했습니다."
                )
            ],
            keyDiscussionPoints: ["토큰 만료 정책"],
            decisions: ["액세스 토큰 수명을 30분으로 설정"],
            actionItems: [
                ActionItem(assignee: "김개발", task: "API 명세 작성", deadline: nil)
            ],
            deadlines: [],
            unresolvedIssues: ["리프레시 토큰 회전 정책"],
            followUpItems: ["보안팀 검토 요청"]
        )
        let builder = NotionPageBuilder(
            titleProperty: "Name",
            sourceHashProperty: "Source Hash",
            additionalProperties: [
                NotionAdditionalProperty(name: "생성 날짜", valueSource: .createdTime),
                NotionAdditionalProperty(name: "회의 날짜", valueSource: .recordingDate),
                NotionAdditionalProperty(name: "원본 파일명", valueSource: .sourceFileName)
            ]
        )

        let data = try builder.build(
            dataSourceID: String(repeating: "a", count: 32),
            title: "백엔드 회의록",
            contentHash: String(repeating: "b", count: 64),
            sourceFileName: "meeting.m4a",
            sourceModificationDate: Date(timeIntervalSince1970: 1_700_000_000),
            minutes: minutes
        )

        XCTAssertLessThan(data.count, 500_000)
        let json = try JSONDecoder().decode(JSONValue.self, from: data)
        guard case .object(let root) = json,
              let childrenValue = root["children"],
              case .array(let children) = childrenValue else {
            return XCTFail("Notion 페이지 본문이 유효하지 않습니다.")
        }
        XCTAssertLessThanOrEqual(children.count, 100)

        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let properties = try XCTUnwrap(document["properties"] as? [String: Any])
        XCTAssertNil(properties["생성 날짜"])
        let meetingDate = try XCTUnwrap(properties["회의 날짜"] as? [String: Any])
        let dateValue = try XCTUnwrap(meetingDate["date"] as? [String: Any])
        XCTAssertNotNil(dateValue["start"] as? String)
        let sourceFileName = try XCTUnwrap(
            properties["원본 파일명"] as? [String: Any]
        )
        XCTAssertNotNil(sourceFileName["rich_text"] as? [[String: Any]])
        XCTAssertTrue(String(data: data, encoding: .utf8)?.contains("주제별 상세 논의") == true)
        XCTAssertTrue(String(data: data, encoding: .utf8)?.contains("잦은 재인증 우려") == true)
    }
}
