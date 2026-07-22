import Foundation

struct HTTPResult {
    let data: Data
    let response: HTTPURLResponse
}

protocol HTTPClient {
    func data(for request: URLRequest) async throws -> HTTPResult
    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> HTTPResult
}

struct URLSessionHTTPClient: HTTPClient {
    let session: URLSession

    func data(for request: URLRequest) async throws -> HTTPResult {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProcessingError.remoteService(
                service: "HTTP",
                statusCode: nil,
                retryable: true
            )
        }
        return HTTPResult(data: data, response: httpResponse)
    }

    func upload(for request: URLRequest, fromFile fileURL: URL) async throws -> HTTPResult {
        let (data, response) = try await session.upload(for: request, fromFile: fileURL)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ProcessingError.remoteService(
                service: "HTTP",
                statusCode: nil,
                retryable: true
            )
        }
        return HTTPResult(data: data, response: httpResponse)
    }
}

struct RemoteAPIError: Error {
    let service: String
    let statusCode: Int
    let retryAfter: TimeInterval?

    var isRetryable: Bool {
        statusCode == 408 || statusCode == 429 || statusCode == 529 || statusCode >= 500
    }

    var safeProcessingError: ProcessingError {
        .remoteService(
            service: service,
            statusCode: statusCode,
            retryable: isRetryable
        )
    }
}

enum HTTPResponseValidator {
    static func validate(_ result: HTTPResult, service: String) throws -> Data {
        guard (200..<300).contains(result.response.statusCode) else {
            throw RemoteAPIError(
                service: service,
                statusCode: result.response.statusCode,
                retryAfter: retryAfter(from: result.response)
            )
        }
        return result.data
    }

    private static func retryAfter(from response: HTTPURLResponse) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After") else { return nil }
        return TimeInterval(value)
    }
}
