import Foundation
import MeetingMinutesIPC

protocol NotionService {
    func findPage(contentHash: String) async throws -> NotionPageReference?
    func createPage(
        title: String,
        contentHash: String,
        sourceFileName: String,
        sourceModificationDate: Date,
        minutes: MeetingMinutes
    ) async throws -> NotionPageReference
}

actor NotionClient: NotionService {
    private let config: AppConfig.Notion
    private let requestTimeout: TimeInterval
    private let httpClient: HTTPClient
    private let retryPolicy: RetryPolicy
    private let pageBuilder: NotionPageBuilder
    private let decoder: JSONDecoder
    private var resolvedDataSourceID: String?
    private var schemaValidated = false

    init(
        config: AppConfig.Notion,
        requestTimeout: TimeInterval,
        httpClient: HTTPClient,
        retryPolicy: RetryPolicy
    ) {
        self.config = config
        self.requestTimeout = requestTimeout
        self.httpClient = httpClient
        self.retryPolicy = retryPolicy
        self.pageBuilder = NotionPageBuilder(
            titleProperty: config.titleProperty,
            sourceHashProperty: config.sourceHashProperty,
            additionalProperties: config.additionalProperties
        )

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
    }

    func findPage(contentHash: String) async throws -> NotionPageReference? {
        let dataSourceID = try await readyDataSourceID()
        let url = try notionURL("/v1/data_sources/\(dataSourceID)/query")
        var request = authorizedRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(
            JSONValue.object([
                "filter": .object([
                    "property": .string(config.sourceHashProperty),
                    "rich_text": .object(["equals": .string(contentHash)])
                ]),
                "page_size": .number(2)
            ])
        )

        let result = try await retryPolicy.execute {
            try await httpClient.data(for: request)
        }
        let data = try HTTPResponseValidator.validate(result, service: "Notion")
        do {
            let response = try decoder.decode(NotionQueryResponse.self, from: data)
            return response.results
                .first(where: { $0.inTrash != true })
                .map { NotionPageReference(id: $0.id, url: $0.url) }
        } catch {
            throw ProcessingError.remoteService(
                service: "Notion 응답 해석",
                statusCode: nil,
                retryable: false
            )
        }
    }

    func createPage(
        title: String,
        contentHash: String,
        sourceFileName: String,
        sourceModificationDate: Date,
        minutes: MeetingMinutes
    ) async throws -> NotionPageReference {
        let dataSourceID = try await readyDataSourceID()
        let body = try pageBuilder.build(
            dataSourceID: dataSourceID,
            title: title,
            contentHash: contentHash,
            sourceFileName: sourceFileName,
            sourceModificationDate: sourceModificationDate,
            minutes: minutes
        )
        let url = try notionURL("/v1/pages")
        var request = authorizedRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body

        // Page creation is not blindly retried. A retry always starts with findPage(hash:).
        let result = try await httpClient.data(for: request)
        let data = try HTTPResponseValidator.validate(result, service: "Notion")
        do {
            let page = try decoder.decode(NotionCreatePageResponse.self, from: data)
            return NotionPageReference(id: page.id, url: page.url)
        } catch {
            throw ProcessingError.remoteService(
                service: "Notion 응답 해석",
                statusCode: nil,
                retryable: true
            )
        }
    }

    private func readyDataSourceID() async throws -> String {
        let dataSourceID: String
        if let resolvedDataSourceID {
            dataSourceID = resolvedDataSourceID
        } else if let configured = config.dataSourceID {
            dataSourceID = try validatedIdentifier(configured)
            resolvedDataSourceID = dataSourceID
        } else if let databaseID = config.databaseID {
            dataSourceID = try await resolveDataSourceID(databaseID: databaseID)
            resolvedDataSourceID = dataSourceID
        } else {
            throw ProcessingError.invalidConfiguration("Notion 데이터 소스 ID가 없습니다.")
        }

        if !schemaValidated {
            try await validateSchema(dataSourceID: dataSourceID)
            schemaValidated = true
        }
        return dataSourceID
    }

    private func resolveDataSourceID(databaseID: String) async throws -> String {
        let databaseID = try validatedIdentifier(databaseID)
        let url = try notionURL("/v1/databases/\(databaseID)")
        let request = authorizedRequest(url: url)
        let result = try await retryPolicy.execute {
            try await httpClient.data(for: request)
        }
        let data = try HTTPResponseValidator.validate(result, service: "Notion")

        do {
            let database = try decoder.decode(NotionDatabaseResponse.self, from: data)
            guard database.dataSources.count == 1,
                  let id = database.dataSources.first?.id else {
                throw ProcessingError.invalidConfiguration(
                    "Notion 데이터베이스에 데이터 소스가 여러 개입니다. dataSourceID를 지정하세요."
                )
            }
            return try validatedIdentifier(id)
        } catch let error as ProcessingError {
            throw error
        } catch {
            throw ProcessingError.invalidConfiguration(
                "Notion 데이터베이스에서 데이터 소스 ID를 확인할 수 없습니다."
            )
        }
    }

    private func validateSchema(dataSourceID: String) async throws {
        let url = try notionURL("/v1/data_sources/\(dataSourceID)")
        let request = authorizedRequest(url: url)
        let result = try await retryPolicy.execute {
            try await httpClient.data(for: request)
        }
        let data = try HTTPResponseValidator.validate(result, service: "Notion")

        do {
            let source = try decoder.decode(NotionDataSourceResponse.self, from: data)
            guard source.properties[config.titleProperty]?.type == "title" else {
                throw ProcessingError.invalidConfiguration(
                    "Notion의 '\(config.titleProperty)' 속성은 Title 타입이어야 합니다."
                )
            }
            guard source.properties[config.sourceHashProperty]?.type == "rich_text" else {
                throw ProcessingError.invalidConfiguration(
                    "Notion의 '\(config.sourceHashProperty)' 속성은 Rich text 타입이어야 합니다."
                )
            }
            for property in config.additionalProperties {
                guard source.properties[property.name]?.type == property.valueSource.notionType else {
                    throw ProcessingError.invalidConfiguration(
                        "Notion의 '\(property.name)' 속성은 \(property.valueSource.notionType) 타입이어야 합니다."
                    )
                }
            }
        } catch let error as ProcessingError {
            throw error
        } catch {
            throw ProcessingError.invalidConfiguration("Notion 데이터 소스 스키마를 읽을 수 없습니다.")
        }
    }

    private func authorizedRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue(config.apiVersion, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func notionURL(_ path: String) throws -> URL {
        guard let url = URL(string: "https://api.notion.com\(path)") else {
            throw ProcessingError.invalidConfiguration("Notion API URL을 만들 수 없습니다.")
        }
        return url
    }

    private func validatedIdentifier(_ value: String) throws -> String {
        let normalized = value.replacingOccurrences(of: "-", with: "")
        guard normalized.count == 32,
              normalized.allSatisfy({ $0.isHexDigit }) else {
            throw ProcessingError.invalidConfiguration("Notion ID 형식이 유효하지 않습니다.")
        }
        return value
    }
}
