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
        XCTAssertTrue(output.topicDiscussions.isEmpty)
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
        XCTAssertTrue(json.contains("\"topicDiscussions\""))
        XCTAssertTrue(json.contains("\"discussionFlow\""))
    }

    func testDecodingCachedResultWithoutTopicDiscussionsRemainsCompatible() throws {
        let legacyJSON = """
        {
          "shouldCreateMinutes": true,
          "classification": "workMeeting",
          "workCategories": ["backend"],
          "skipReason": null,
          "summary": "기존 회의록",
          "keyDiscussionPoints": [],
          "decisions": [],
          "actionItems": [],
          "deadlines": [],
          "unresolvedIssues": [],
          "followUpItems": []
        }
        """

        let decoded = try JSONDecoder().decode(
            MeetingMinutes.self,
            from: Data(legacyJSON.utf8)
        )

        XCTAssertTrue(decoded.topicDiscussions.isEmpty)
        XCTAssertEqual(decoded.summary, "기존 회의록")
    }

    func testFourHourAudioProducesEightThirtyMinuteRanges() throws {
        let ranges = AudioChunker.timeRanges(duration: 4 * 60 * 60)

        XCTAssertEqual(ranges.count, 8)
        XCTAssertEqual(ranges.first?.start, 0)
        XCTAssertEqual(ranges.first?.end, 30 * 60)
        XCTAssertEqual(ranges.last?.start, 3.5 * 60 * 60)
        XCTAssertEqual(ranges.last?.end, 4 * 60 * 60)
    }

    func testGeminiFallsBackAfterPrimaryModelQuotaExhaustion() async throws {
        let audioURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).m4a")
        try Data([0x01]).write(to: audioURL)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let httpClient = GeminiFallbackHTTPClient()
        let client = GeminiClient(
            config: AppConfig.Gemini(
                apiKey: "test-key",
                model: "primary-model",
                fallbackModels: ["fallback-model"],
                promptURL: audioURL,
                requestTimeoutSeconds: 10,
                fileProcessingTimeoutSeconds: 10
            ),
            httpClient: httpClient,
            retryPolicy: RetryPolicy(maxAttempts: 1, baseDelaySeconds: 0.001)
        )

        let generated = try await client.generateMinutes(
            audioURL: audioURL,
            audioFormat: AudioFormat(fileExtension: "m4a", mimeType: "audio/m4a"),
            prompt: "상세 회의록을 작성하세요."
        )

        XCTAssertEqual(generated.model, "fallback-model")
        XCTAssertEqual(generated.minutes.summary, "상세 요약")
        XCTAssertEqual(httpClient.interactionModels, ["primary-model", "fallback-model"])
    }
}

private final class GeminiFallbackHTTPClient: HTTPClient {
    private(set) var interactionModels: [String] = []

    func data(for request: URLRequest) async throws -> HTTPResult {
        let url = try XCTUnwrap(request.url)
        if url.path == "/upload/v1beta/files" {
            return result(
                url: url,
                statusCode: 200,
                headers: [
                    "x-goog-upload-url":
                        "https://generativelanguage.googleapis.com/test-upload"
                ]
            )
        }
        if url.path == "/v1beta/interactions" {
            let body = try XCTUnwrap(request.httpBody)
            let document = try XCTUnwrap(
                JSONSerialization.jsonObject(with: body) as? [String: Any]
            )
            let model = try XCTUnwrap(document["model"] as? String)
            interactionModels.append(model)
            if model == "primary-model" {
                return result(url: url, statusCode: 429)
            }

            let minutes = MeetingMinutes(
                shouldCreateMinutes: true,
                classification: .workMeeting,
                workCategories: [.backend],
                skipReason: nil,
                summary: "상세 요약",
                topicDiscussions: [
                    TopicDiscussion(
                        topic: "보증금 처리",
                        timeRange: "00:01:00~00:10:00",
                        background: "경매 종료 처리가 필요함",
                        discussionFlow: ["건별 처리와 일괄 처리를 비교함"],
                        viewpoints: ["일괄 처리가 효율적이라는 의견"],
                        conclusion: "일괄 처리로 결정"
                    )
                ],
                keyDiscussionPoints: ["처리 방식 비교"],
                decisions: ["일괄 처리"],
                actionItems: [],
                deadlines: [],
                unresolvedIssues: [],
                followUpItems: []
            )
            let minutesData = try JSONEncoder().encode(minutes)
            let outputText = try XCTUnwrap(String(data: minutesData, encoding: .utf8))
            let responseData = try JSONSerialization.data(
                withJSONObject: ["outputText": outputText]
            )
            return result(url: url, statusCode: 200, data: responseData)
        }
        if request.httpMethod == "DELETE" {
            return result(url: url, statusCode: 200)
        }
        return result(url: url, statusCode: 500)
    }

    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> HTTPResult {
        let url = try XCTUnwrap(request.url)
        let response = """
        {
          "file": {
            "name": "files/test_file",
            "uri": "https://generativelanguage.googleapis.com/v1beta/files/test_file",
            "mimeType": "audio/m4a",
            "state": "ACTIVE"
          }
        }
        """
        return result(url: url, statusCode: 200, data: Data(response.utf8))
    }

    private func result(
        url: URL,
        statusCode: Int,
        data: Data = Data(),
        headers: [String: String]? = nil
    ) -> HTTPResult {
        HTTPResult(
            data: data,
            response: HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: headers
            )!
        )
    }
}
