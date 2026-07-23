import Foundation
import MeetingMinutesIPC
import XCTest
@testable import MeetingMinutesGUI

final class NotionSchemaManagerTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MockNotionURLProtocol.reset()
    }

    override func tearDown() {
        MockNotionURLProtocol.reset()
        super.tearDown()
    }

    func testAlreadyValidSchemaDoesNotPatchDataSource() async throws {
        MockNotionURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            return (200, Self.dataSourceJSON(titleName: "회의록", includesSourceHash: true))
        }
        let manager = NotionSchemaManager(session: makeSession())

        let result = try await manager.ensureRequiredProperties(
            configuration: configuration()
        )

        XCTAssertEqual(
            result,
            NotionSchemaUpdateResult(
                titlePropertyRenamed: false,
                sourceHashPropertyAdded: false
            )
        )
        XCTAssertEqual(MockNotionURLProtocol.recordedRequests.count, 1)
    }

    func testRenamesTitleAndAddsRichTextPropertyInOnePatch() async throws {
        MockNotionURLProtocol.handler = { request in
            if request.httpMethod == "GET" {
                return (200, Self.dataSourceJSON(titleName: "Name", includesSourceHash: false))
            }
            XCTAssertEqual(request.httpMethod, "PATCH")
            return (200, Self.dataSourceJSON(titleName: "회의록", includesSourceHash: true))
        }
        let manager = NotionSchemaManager(session: makeSession())

        let result = try await manager.ensureRequiredProperties(
            configuration: configuration()
        )

        XCTAssertEqual(
            result,
            NotionSchemaUpdateResult(
                titlePropertyRenamed: true,
                sourceHashPropertyAdded: true
            )
        )
        let patch = try XCTUnwrap(
            MockNotionURLProtocol.recordedRequests.first { $0.httpMethod == "PATCH" }
        )
        let body = try XCTUnwrap(patch.httpBody)
        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let properties = try XCTUnwrap(document["properties"] as? [String: Any])
        let title = try XCTUnwrap(properties["title"] as? [String: Any])
        XCTAssertEqual(title["name"] as? String, "회의록")
        let sourceHash = try XCTUnwrap(properties["Source Hash"] as? [String: Any])
        XCTAssertNotNil(sourceHash["rich_text"] as? [String: Any])
    }

    func testDatabaseTargetResolvesItsSingleDataSource() async throws {
        MockNotionURLProtocol.handler = { request in
            if request.url?.path.hasPrefix("/v1/databases/") == true {
                let data = try JSONSerialization.data(
                    withJSONObject: [
                        "data_sources": [
                            ["id": "abcdefabcdefabcdefabcdefabcdefab"]
                        ]
                    ]
                )
                return (200, data)
            }
            return (200, Self.dataSourceJSON(titleName: "회의록", includesSourceHash: true))
        }
        let manager = NotionSchemaManager(session: makeSession())
        var databaseConfiguration = configuration()
        databaseConfiguration = NotionSchemaConfiguration(
            apiKey: databaseConfiguration.apiKey,
            targetKind: .database,
            targetID: databaseConfiguration.targetID,
            apiVersion: databaseConfiguration.apiVersion,
            titlePropertyName: databaseConfiguration.titlePropertyName,
            sourceHashPropertyName: databaseConfiguration.sourceHashPropertyName
        )

        _ = try await manager.ensureRequiredProperties(
            configuration: databaseConfiguration
        )

        XCTAssertEqual(MockNotionURLProtocol.recordedRequests.count, 2)
        XCTAssertTrue(
            MockNotionURLProtocol.recordedRequests.contains {
                $0.url?.path.hasPrefix("/v1/databases/") == true
            }
        )
    }

    func testExistingWrongSourceHashTypeIsNeverConverted() async throws {
        MockNotionURLProtocol.handler = { _ in
            let document: [String: Any] = [
                "properties": [
                    "회의록": ["id": "title", "name": "회의록", "type": "title"],
                    "Source Hash": ["id": "hash", "name": "Source Hash", "type": "number"]
                ]
            ]
            return (200, try JSONSerialization.data(withJSONObject: document))
        }
        let manager = NotionSchemaManager(session: makeSession())

        do {
            _ = try await manager.ensureRequiredProperties(configuration: configuration())
            XCTFail("타입 충돌은 실패해야 합니다.")
        } catch NotionSchemaManagerError.sourceHashTypeConflict(let name) {
            XCTAssertEqual(name, "Source Hash")
        } catch {
            XCTFail("예상하지 못한 오류: \(error)")
        }
        XCTAssertEqual(MockNotionURLProtocol.recordedRequests.count, 1)
        XCTAssertFalse(
            MockNotionURLProtocol.recordedRequests.contains { $0.httpMethod == "PATCH" }
        )
    }

    func testAddsMultipleConfiguredPropertiesInOnePatch() async throws {
        let additionalProperties = [
            NotionAdditionalProperty(name: "생성 날짜", valueSource: .createdTime),
            NotionAdditionalProperty(name: "회의 날짜", valueSource: .recordingDate),
            NotionAdditionalProperty(name: "원본 파일명", valueSource: .sourceFileName)
        ]
        MockNotionURLProtocol.handler = { request in
            if request.httpMethod == "GET" {
                return (200, Self.dataSourceJSON(
                    titleName: "회의록",
                    includesSourceHash: true
                ))
            }
            return (200, Self.dataSourceJSON(
                titleName: "회의록",
                includesSourceHash: true,
                additionalProperties: [
                    "생성 날짜": "created_time",
                    "회의 날짜": "date",
                    "원본 파일명": "rich_text"
                ]
            ))
        }
        let manager = NotionSchemaManager(session: makeSession())
        let base = configuration()
        let configured = NotionSchemaConfiguration(
            apiKey: base.apiKey,
            targetKind: base.targetKind,
            targetID: base.targetID,
            apiVersion: base.apiVersion,
            titlePropertyName: base.titlePropertyName,
            sourceHashPropertyName: base.sourceHashPropertyName,
            additionalProperties: additionalProperties
        )

        let result = try await manager.ensureRequiredProperties(configuration: configured)

        XCTAssertEqual(result.additionalPropertiesAdded, 3)
        let patch = try XCTUnwrap(
            MockNotionURLProtocol.recordedRequests.first { $0.httpMethod == "PATCH" }
        )
        let body = try XCTUnwrap(patch.httpBody)
        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let properties = try XCTUnwrap(document["properties"] as? [String: Any])
        XCTAssertNotNil(
            (properties["생성 날짜"] as? [String: Any])?["created_time"]
        )
        XCTAssertNotNil((properties["회의 날짜"] as? [String: Any])?["date"])
        XCTAssertNotNil((properties["원본 파일명"] as? [String: Any])?["rich_text"])
    }

    func testExistingAdditionalPropertyWithWrongTypeIsNeverConverted() async throws {
        MockNotionURLProtocol.handler = { _ in
            (
                200,
                Self.dataSourceJSON(
                    titleName: "회의록",
                    includesSourceHash: true,
                    additionalProperties: ["생성 날짜": "date"]
                )
            )
        }
        let manager = NotionSchemaManager(session: makeSession())
        let base = configuration()
        let configured = NotionSchemaConfiguration(
            apiKey: base.apiKey,
            targetKind: base.targetKind,
            targetID: base.targetID,
            apiVersion: base.apiVersion,
            titlePropertyName: base.titlePropertyName,
            sourceHashPropertyName: base.sourceHashPropertyName,
            additionalProperties: [
                NotionAdditionalProperty(name: "생성 날짜", valueSource: .createdTime)
            ]
        )

        do {
            _ = try await manager.ensureRequiredProperties(configuration: configured)
            XCTFail("추가 속성 타입 충돌은 실패해야 합니다.")
        } catch NotionSchemaManagerError.additionalPropertyTypeConflict(
            let name,
            let expectedType
        ) {
            XCTAssertEqual(name, "생성 날짜")
            XCTAssertEqual(expectedType, "created_time")
        } catch {
            XCTFail("예상하지 못한 오류: \(error)")
        }
        XCTAssertFalse(
            MockNotionURLProtocol.recordedRequests.contains { $0.httpMethod == "PATCH" }
        )
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockNotionURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func configuration() -> NotionSchemaConfiguration {
        NotionSchemaConfiguration(
            apiKey: "test-notion-token",
            targetKind: .dataSource,
            targetID: "1234567890abcdef1234567890abcdef",
            apiVersion: "2026-03-11",
            titlePropertyName: "회의록",
            sourceHashPropertyName: "Source Hash"
        )
    }

    private static func dataSourceJSON(
        titleName: String,
        includesSourceHash: Bool,
        additionalProperties: [String: String] = [:]
    ) -> Data {
        var properties: [String: Any] = [
            titleName: [
                "id": "title",
                "name": titleName,
                "type": "title",
                "title": [:]
            ]
        ]
        if includesSourceHash {
            properties["Source Hash"] = [
                "id": "source_hash",
                "name": "Source Hash",
                "type": "rich_text",
                "rich_text": [:]
            ]
        }
        for (name, type) in additionalProperties {
            properties[name] = [
                "id": name,
                "name": name,
                "type": type,
                type: [:]
            ]
        }
        return try! JSONSerialization.data(withJSONObject: ["properties": properties])
    }
}

private final class MockNotionURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (statusCode: Int, data: Data))?

    private static let lock = NSLock()
    private static var requests: [URLRequest] = []

    static var recordedRequests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    static func reset() {
        lock.lock()
        requests = []
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let recordedRequest = Self.capturingBody(from: request)

        Self.lock.lock()
        Self.requests.append(recordedRequest)
        let handler = Self.handler
        Self.lock.unlock()

        do {
            let result = try XCTUnwrap(handler)(recordedRequest)
            let response = try XCTUnwrap(
                HTTPURLResponse(
                    url: try XCTUnwrap(recordedRequest.url),
                    statusCode: result.statusCode,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )
            )
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: result.data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func capturingBody(from request: URLRequest) -> URLRequest {
        guard request.httpBody == nil, let stream = request.httpBodyStream else {
            return request
        }

        stream.open()
        defer { stream.close() }

        let bufferSize = 4_096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        var body = Data()
        while true {
            let byteCount = stream.read(buffer, maxLength: bufferSize)
            guard byteCount > 0 else { break }
            body.append(buffer, count: byteCount)
        }

        var recordedRequest = request
        recordedRequest.httpBody = body
        return recordedRequest
    }
}
