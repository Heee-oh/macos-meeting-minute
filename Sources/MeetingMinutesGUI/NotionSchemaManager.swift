import Foundation
import MeetingMinutesIPC

struct NotionSchemaConfiguration {
    let apiKey: String
    let targetKind: NotionTargetKind
    let targetID: String
    let apiVersion: String
    let titlePropertyName: String
    let sourceHashPropertyName: String
    let additionalProperties: [NotionAdditionalProperty]

    init(
        apiKey: String,
        targetKind: NotionTargetKind,
        targetID: String,
        apiVersion: String,
        titlePropertyName: String,
        sourceHashPropertyName: String,
        additionalProperties: [NotionAdditionalProperty] = []
    ) {
        self.apiKey = apiKey
        self.targetKind = targetKind
        self.targetID = targetID
        self.apiVersion = apiVersion
        self.titlePropertyName = titlePropertyName
        self.sourceHashPropertyName = sourceHashPropertyName
        self.additionalProperties = additionalProperties
    }
}

struct NotionSchemaUpdateResult: Equatable {
    let titlePropertyRenamed: Bool
    let sourceHashPropertyAdded: Bool
    let additionalPropertiesAdded: Int

    init(
        titlePropertyRenamed: Bool,
        sourceHashPropertyAdded: Bool,
        additionalPropertiesAdded: Int = 0
    ) {
        self.titlePropertyRenamed = titlePropertyRenamed
        self.sourceHashPropertyAdded = sourceHashPropertyAdded
        self.additionalPropertiesAdded = additionalPropertiesAdded
    }

    var summary: String {
        var changes: [String] = []
        if titlePropertyRenamed {
            changes.append("제목 속성 이름을 변경")
        }
        if sourceHashPropertyAdded {
            changes.append("중복 방지 속성을 추가")
        }
        if additionalPropertiesAdded > 0 {
            changes.append("추가 속성 \(additionalPropertiesAdded)개를 생성")
        }
        guard !changes.isEmpty else {
            return "Notion 속성이 이미 올바르게 구성되어 있습니다."
        }
        return "Notion에서 \(changes.joined(separator: "하고 "))했습니다."
    }
}

protocol NotionSchemaManaging {
    func ensureRequiredProperties(
        configuration: NotionSchemaConfiguration
    ) async throws -> NotionSchemaUpdateResult
}

enum NotionSchemaManagerError: LocalizedError {
    case unauthorized
    case forbidden
    case targetNotFound
    case invalidTarget
    case multipleDataSources
    case invalidResponse
    case titlePropertyMissing
    case titleNameConflict
    case sourceHashTypeConflict(String)
    case additionalPropertyTypeConflict(name: String, expectedType: String)
    case networkFailure
    case requestFailed(Int)

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "Notion API 토큰이 유효하지 않습니다."
        case .forbidden:
            return "Notion Integration에 데이터 소스 수정 권한이 없습니다."
        case .targetNotFound:
            return "Notion 대상이 없거나 Integration에 공유되지 않았습니다."
        case .invalidTarget:
            return "설정한 Notion 데이터베이스에서 데이터 소스를 찾지 못했습니다."
        case .multipleDataSources:
            return "데이터 소스가 여러 개입니다. GUI에서 데이터 소스 ID를 직접 선택하세요."
        case .invalidResponse:
            return "Notion 데이터 소스 응답을 해석하지 못했습니다."
        case .titlePropertyMissing:
            return "Notion 데이터 소스의 필수 Title 속성을 찾지 못했습니다."
        case .titleNameConflict:
            return "지정한 제목 속성 이름을 다른 속성이 이미 사용하고 있습니다."
        case .sourceHashTypeConflict(let name):
            return "Notion의 '\(name)' 속성이 Rich text 타입이 아닙니다. 데이터 보호를 위해 자동 변환하지 않았습니다."
        case .additionalPropertyTypeConflict(let name, let expectedType):
            return "Notion의 '\(name)' 속성이 \(expectedType) 타입이 아닙니다. 데이터 보호를 위해 자동 변환하지 않았습니다."
        case .networkFailure:
            return "Notion에 연결하지 못했습니다. 네트워크 상태를 확인하세요."
        case .requestFailed(let statusCode):
            return "Notion 속성 요청이 실패했습니다. (HTTP \(statusCode))"
        }
    }
}

struct NotionSchemaManager: NotionSchemaManaging {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 60
            self.session = URLSession(configuration: configuration)
        }
    }

    func ensureRequiredProperties(
        configuration: NotionSchemaConfiguration
    ) async throws -> NotionSchemaUpdateResult {
        let dataSourceID = try await resolvedDataSourceID(configuration: configuration)
        let current = try await retrieveDataSource(
            id: dataSourceID,
            configuration: configuration
        )
        let update = try propertyUpdate(for: current, configuration: configuration)

        guard !update.properties.isEmpty else {
            return update.result
        }

        let url = try notionURL("/v1/data_sources/\(dataSourceID)")
        var request = authorizedRequest(url: url, configuration: configuration)
        request.httpMethod = "PATCH"
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["properties": update.properties]
        )
        let data = try await responseData(for: request)
        let updated = try decodeDataSource(data)
        try validateUpdatedDataSource(updated, configuration: configuration)
        return update.result
    }

    private func resolvedDataSourceID(
        configuration: NotionSchemaConfiguration
    ) async throws -> String {
        guard configuration.targetKind == .database else {
            return configuration.targetID
        }

        let url = try notionURL("/v1/databases/\(configuration.targetID)")
        let request = authorizedRequest(url: url, configuration: configuration)
        let data = try await responseData(for: request)
        let response: DatabaseResponse
        do {
            response = try decoder.decode(DatabaseResponse.self, from: data)
        } catch {
            throw NotionSchemaManagerError.invalidResponse
        }
        guard !response.dataSources.isEmpty else {
            throw NotionSchemaManagerError.invalidTarget
        }
        guard response.dataSources.count == 1, let id = response.dataSources.first?.id else {
            throw NotionSchemaManagerError.multipleDataSources
        }
        return id
    }

    private func retrieveDataSource(
        id: String,
        configuration: NotionSchemaConfiguration
    ) async throws -> DataSourceResponse {
        let url = try notionURL("/v1/data_sources/\(id)")
        let request = authorizedRequest(url: url, configuration: configuration)
        return try decodeDataSource(await responseData(for: request))
    }

    private func decodeDataSource(_ data: Data) throws -> DataSourceResponse {
        do {
            return try decoder.decode(DataSourceResponse.self, from: data)
        } catch {
            throw NotionSchemaManagerError.invalidResponse
        }
    }

    private func propertyUpdate(
        for dataSource: DataSourceResponse,
        configuration: NotionSchemaConfiguration
    ) throws -> PropertyUpdate {
        guard let titleEntry = dataSource.properties.first(where: { $0.value.type == "title" }) else {
            throw NotionSchemaManagerError.titlePropertyMissing
        }
        if let collision = dataSource.properties[configuration.titlePropertyName],
           collision.type != "title" {
            throw NotionSchemaManagerError.titleNameConflict
        }

        var properties: [String: Any] = [:]
        let currentTitleName = titleEntry.value.name ?? titleEntry.key
        let shouldRenameTitle = currentTitleName != configuration.titlePropertyName
        if shouldRenameTitle {
            properties[titleEntry.value.id] = ["name": configuration.titlePropertyName]
        }

        let shouldAddSourceHash: Bool
        if let sourceHash = dataSource.properties[configuration.sourceHashPropertyName] {
            guard sourceHash.type == "rich_text" else {
                throw NotionSchemaManagerError.sourceHashTypeConflict(
                    configuration.sourceHashPropertyName
                )
            }
            shouldAddSourceHash = false
        } else {
            properties[configuration.sourceHashPropertyName] = ["rich_text": [:]]
            shouldAddSourceHash = true
        }

        var additionalPropertiesAdded = 0
        for property in configuration.additionalProperties {
            if let existing = dataSource.properties[property.name] {
                guard existing.type == property.valueSource.notionType else {
                    throw NotionSchemaManagerError.additionalPropertyTypeConflict(
                        name: property.name,
                        expectedType: property.valueSource.notionType
                    )
                }
            } else {
                properties[property.name] = [
                    property.valueSource.notionType: [:] as [String: Any]
                ]
                additionalPropertiesAdded += 1
            }
        }

        return PropertyUpdate(
            properties: properties,
            result: NotionSchemaUpdateResult(
                titlePropertyRenamed: shouldRenameTitle,
                sourceHashPropertyAdded: shouldAddSourceHash,
                additionalPropertiesAdded: additionalPropertiesAdded
            )
        )
    }

    private func validateUpdatedDataSource(
        _ dataSource: DataSourceResponse,
        configuration: NotionSchemaConfiguration
    ) throws {
        guard dataSource.properties[configuration.titlePropertyName]?.type == "title",
              dataSource.properties[configuration.sourceHashPropertyName]?.type == "rich_text" else {
            throw NotionSchemaManagerError.invalidResponse
        }
        guard configuration.additionalProperties.allSatisfy({
            dataSource.properties[$0.name]?.type == $0.valueSource.notionType
        }) else {
            throw NotionSchemaManagerError.invalidResponse
        }
    }

    private func authorizedRequest(
        url: URL,
        configuration: NotionSchemaConfiguration
    ) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue(configuration.apiVersion, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func responseData(for request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw NotionSchemaManagerError.networkFailure
        }
        guard let response = response as? HTTPURLResponse else {
            throw NotionSchemaManagerError.invalidResponse
        }
        switch response.statusCode {
        case 200..<300:
            return data
        case 401:
            throw NotionSchemaManagerError.unauthorized
        case 403:
            throw NotionSchemaManagerError.forbidden
        case 404:
            throw NotionSchemaManagerError.targetNotFound
        default:
            throw NotionSchemaManagerError.requestFailed(response.statusCode)
        }
    }

    private func notionURL(_ path: String) throws -> URL {
        guard let url = URL(string: "https://api.notion.com\(path)") else {
            throw NotionSchemaManagerError.invalidTarget
        }
        return url
    }

    private var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

private extension NotionSchemaManager {
    struct DatabaseResponse: Decodable {
        let dataSources: [DataSourceReference]
    }

    struct DataSourceReference: Decodable {
        let id: String
    }

    struct DataSourceResponse: Decodable {
        let properties: [String: DataSourceProperty]
    }

    struct DataSourceProperty: Decodable {
        let id: String
        let name: String?
        let type: String
    }

    struct PropertyUpdate {
        let properties: [String: Any]
        let result: NotionSchemaUpdateResult
    }
}
