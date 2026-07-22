import Foundation

struct NotionPageReference: Codable, Equatable {
    let id: String
    let url: String?
}

struct NotionDatabaseResponse: Decodable {
    struct DataSourceReference: Decodable {
        let id: String
    }

    let dataSources: [DataSourceReference]
}

struct NotionDataSourceResponse: Decodable {
    struct PropertySchema: Decodable {
        let id: String?
        let type: String
    }

    let properties: [String: PropertySchema]
}

struct NotionQueryResponse: Decodable {
    struct Result: Decodable {
        let id: String
        let url: String?
        let inTrash: Bool?
    }

    let results: [Result]
}

struct NotionCreatePageResponse: Decodable {
    let id: String
    let url: String?
}
