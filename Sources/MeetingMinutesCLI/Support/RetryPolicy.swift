import Foundation

struct RetryPolicy {
    let maxAttempts: Int
    let baseDelaySeconds: TimeInterval

    func execute<T>(_ operation: () async throws -> T) async throws -> T {
        var attempt = 1

        while true {
            do {
                return try await operation()
            } catch {
                guard attempt < maxAttempts, isRetryable(error) else {
                    throw normalized(error)
                }

                let serverDelay = (error as? RemoteAPIError)?.retryAfter
                let exponential = baseDelaySeconds * pow(2, Double(attempt - 1))
                let jitter = Double.random(in: 0...(baseDelaySeconds / 2))
                let delay = max(serverDelay ?? 0, exponential + jitter)
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                attempt += 1
            }
        }
    }

    private func isRetryable(_ error: Error) -> Bool {
        if let remoteError = error as? RemoteAPIError {
            return remoteError.isRetryable
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut,
                 .cannotFindHost,
                 .cannotConnectToHost,
                 .networkConnectionLost,
                 .dnsLookupFailed,
                 .notConnectedToInternet,
                 .resourceUnavailable,
                 .internationalRoamingOff,
                 .callIsActive,
                 .dataNotAllowed:
                return true
            default:
                return false
            }
        }
        if let processingError = error as? ProcessingError {
            return processingError.isRetryable
        }
        return false
    }

    private func normalized(_ error: Error) -> Error {
        if let remoteError = error as? RemoteAPIError {
            return remoteError.safeProcessingError
        }
        if error is URLError {
            return ProcessingError.remoteService(
                service: "네트워크",
                statusCode: nil,
                retryable: isRetryable(error)
            )
        }
        return error
    }
}
