import Foundation

protocol GeminiService {
    func generateMinutes(
        audioURL: URL,
        audioFormat: AudioFormat,
        prompt: String
    ) async throws -> MeetingMinutes
}

struct GeminiClient: GeminiService {
    private let apiKey: String
    private let model: String
    private let requestTimeout: TimeInterval
    private let processingTimeout: TimeInterval
    private let httpClient: HTTPClient
    private let retryPolicy: RetryPolicy
    private let encoder = JSONEncoder()
    private let decoder: JSONDecoder

    init(
        config: AppConfig.Gemini,
        httpClient: HTTPClient,
        retryPolicy: RetryPolicy
    ) {
        self.apiKey = config.apiKey
        self.model = config.model
        self.requestTimeout = config.requestTimeoutSeconds
        self.processingTimeout = config.fileProcessingTimeoutSeconds
        self.httpClient = httpClient
        self.retryPolicy = retryPolicy

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
    }

    func generateMinutes(
        audioURL: URL,
        audioFormat: AudioFormat,
        prompt: String
    ) async throws -> MeetingMinutes {
        let uploadedFile = try await upload(audioURL, format: audioFormat)

        do {
            let activeFile = try await waitUntilActive(uploadedFile)
            let minutes = try await createInteraction(file: activeFile, prompt: prompt)
                .privacySanitized()
            try minutes.validate()
            try? await delete(file: activeFile)
            return minutes
        } catch {
            try? await delete(file: uploadedFile)
            throw error
        }
    }

    private func upload(_ url: URL, format: AudioFormat) async throws -> GeminiFile {
        let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard fileSize > 0 else {
            throw ProcessingError.invalidFile("빈 음성 파일은 업로드할 수 없습니다.")
        }
        guard fileSize <= 2_000_000_000 else {
            throw ProcessingError.invalidFile("Gemini 업로드 제한인 2GB를 초과한 파일입니다.")
        }

        let uploadURL = URL(string: "https://generativelanguage.googleapis.com/upload/v1beta/files")!
        var startRequest = URLRequest(url: uploadURL, timeoutInterval: requestTimeout)
        startRequest.httpMethod = "POST"
        startRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        startRequest.setValue("resumable", forHTTPHeaderField: "X-Goog-Upload-Protocol")
        startRequest.setValue("start", forHTTPHeaderField: "X-Goog-Upload-Command")
        startRequest.setValue(String(fileSize), forHTTPHeaderField: "X-Goog-Upload-Header-Content-Length")
        startRequest.setValue(format.mimeType, forHTTPHeaderField: "X-Goog-Upload-Header-Content-Type")
        startRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        startRequest.httpBody = try encoder.encode(
            JSONValue.object([
                "file": .object([
                    "display_name": .string("meeting-audio.\(format.fileExtension)")
                ])
            ])
        )

        let startResult = try await retryPolicy.execute {
            try await httpClient.data(for: startRequest)
        }
        _ = try HTTPResponseValidator.validate(startResult, service: "Gemini")

        guard let uploadURLString = startResult.response.value(
            forHTTPHeaderField: "x-goog-upload-url"
        ),
        let resumableURL = URL(string: uploadURLString),
        resumableURL.scheme == "https",
        resumableURL.host?.hasSuffix("googleapis.com") == true else {
            throw ProcessingError.invalidGeminiResponse("Gemini 업로드 URL이 유효하지 않습니다.")
        }

        var uploadRequest = URLRequest(url: resumableURL, timeoutInterval: requestTimeout)
        uploadRequest.httpMethod = "POST"
        uploadRequest.setValue(String(fileSize), forHTTPHeaderField: "Content-Length")
        uploadRequest.setValue("0", forHTTPHeaderField: "X-Goog-Upload-Offset")
        uploadRequest.setValue("upload, finalize", forHTTPHeaderField: "X-Goog-Upload-Command")
        uploadRequest.setValue(format.mimeType, forHTTPHeaderField: "Content-Type")

        let uploadResult = try await retryPolicy.execute {
            try await httpClient.upload(for: uploadRequest, fromFile: url)
        }
        let data = try HTTPResponseValidator.validate(uploadResult, service: "Gemini")
        do {
            return try decoder.decode(GeminiFileEnvelope.self, from: data).file
        } catch {
            throw ProcessingError.invalidGeminiResponse("Gemini 파일 업로드 응답이 유효하지 않습니다.")
        }
    }

    private func waitUntilActive(_ uploadedFile: GeminiFile) async throws -> GeminiFile {
        if uploadedFile.state == nil || uploadedFile.state == "ACTIVE" {
            return uploadedFile
        }

        let deadline = Date().addingTimeInterval(processingTimeout)
        var current = uploadedFile

        while Date() < deadline {
            if current.state == "ACTIVE" { return current }
            if current.state == "FAILED" {
                throw ProcessingError.invalidGeminiResponse("Gemini가 음성 파일을 처리하지 못했습니다.")
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
            current = try await getFile(named: current.name)
        }

        throw ProcessingError.remoteService(
            service: "Gemini 파일 처리",
            statusCode: nil,
            retryable: true
        )
    }

    private func getFile(named name: String) async throws -> GeminiFile {
        let url = try fileResourceURL(name: name)
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        let result = try await retryPolicy.execute {
            try await httpClient.data(for: request)
        }
        let data = try HTTPResponseValidator.validate(result, service: "Gemini")
        do {
            return try decoder.decode(GeminiFile.self, from: data)
        } catch {
            throw ProcessingError.invalidGeminiResponse("Gemini 파일 상태 응답이 유효하지 않습니다.")
        }
    }

    private func createInteraction(file: GeminiFile, prompt: String) async throws -> MeetingMinutes {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProcessingError.invalidConfiguration("회의록 프롬프트가 비어 있습니다.")
        }

        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(
            JSONValue.object([
                "model": .string(model),
                "input": .array([
                    .object([
                        "type": .string("audio"),
                        "uri": .string(file.uri),
                        "mime_type": .string(file.mimeType)
                    ]),
                    .object([
                        "type": .string("text"),
                        "text": .string(prompt)
                    ])
                ]),
                "response_format": .object([
                    "type": .string("text"),
                    "mime_type": .string("application/json"),
                    "schema": Self.minutesSchema
                ])
            ])
        )

        let result = try await retryPolicy.execute {
            try await httpClient.data(for: request)
        }
        let data = try HTTPResponseValidator.validate(result, service: "Gemini")

        do {
            let interaction = try decoder.decode(GeminiInteractionResponse.self, from: data)
            guard let text = interaction.resolvedText,
                  let jsonData = text.data(using: .utf8) else {
                throw ProcessingError.invalidGeminiResponse("Gemini 응답에 JSON 결과가 없습니다.")
            }
            return try JSONDecoder().decode(MeetingMinutes.self, from: jsonData)
        } catch let error as ProcessingError {
            throw error
        } catch {
            throw ProcessingError.invalidGeminiResponse("Gemini 회의록 JSON을 해석할 수 없습니다.")
        }
    }

    private func delete(file: GeminiFile) async throws {
        let url = try fileResourceURL(name: file.name)
        var request = URLRequest(url: url, timeoutInterval: requestTimeout)
        request.httpMethod = "DELETE"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        let result = try await httpClient.data(for: request)
        _ = try HTTPResponseValidator.validate(result, service: "Gemini")
    }

    private func fileResourceURL(name: String) throws -> URL {
        guard name.hasPrefix("files/"),
              name.dropFirst("files/".count).allSatisfy({
                  $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_"
              }),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/\(name)") else {
            throw ProcessingError.invalidGeminiResponse("Gemini 파일 식별자가 유효하지 않습니다.")
        }
        return url
    }

    private static let minutesSchema: JSONValue = {
        let nullableString: JSONValue = .object([
            "type": .array([.string("string"), .string("null")])
        ])
        let deadline: JSONValue = .object([
            "type": .string("object"),
            "additionalProperties": .bool(false),
            "properties": .object([
                "subject": .object(["type": .string("string")]),
                "owner": nullableString,
                "normalizedDate": nullableString,
                "originalExpression": .object(["type": .string("string")])
            ]),
            "required": .array([
                .string("subject"),
                .string("owner"),
                .string("normalizedDate"),
                .string("originalExpression")
            ])
        ])
        let nullableDeadline: JSONValue = .object([
            "anyOf": .array([
                deadline,
                .object(["type": .string("null")])
            ])
        ])
        let stringArray: JSONValue = .object([
            "type": .string("array"),
            "items": .object(["type": .string("string")]),
            "maxItems": .number(100)
        ])

        return .object([
            "type": .string("object"),
            "additionalProperties": .bool(false),
            "properties": .object([
                "shouldCreateMinutes": .object(["type": .string("boolean")]),
                "classification": .object([
                    "type": .string("string"),
                    "enum": .array(MeetingClassification.allCases.map { .string($0.rawValue) })
                ]),
                "workCategories": .object([
                    "type": .string("array"),
                    "items": .object([
                        "type": .string("string"),
                        "enum": .array(WorkCategory.allCases.map { .string($0.rawValue) })
                    ]),
                    "maxItems": .number(Double(WorkCategory.allCases.count))
                ]),
                "skipReason": nullableString,
                "summary": .object(["type": .string("string")]),
                "keyDiscussionPoints": stringArray,
                "decisions": stringArray,
                "actionItems": .object([
                    "type": .string("array"),
                    "maxItems": .number(100),
                    "items": .object([
                        "type": .string("object"),
                        "additionalProperties": .bool(false),
                        "properties": .object([
                            "assignee": .object(["type": .string("string")]),
                            "task": .object(["type": .string("string")]),
                            "deadline": nullableDeadline
                        ]),
                        "required": .array([
                            .string("assignee"), .string("task"), .string("deadline")
                        ])
                    ])
                ]),
                "deadlines": .object([
                    "type": .string("array"),
                    "maxItems": .number(100),
                    "items": deadline
                ]),
                "unresolvedIssues": stringArray,
                "followUpItems": stringArray
            ]),
            "required": .array([
                .string("shouldCreateMinutes"),
                .string("classification"),
                .string("workCategories"),
                .string("skipReason"),
                .string("summary"),
                .string("keyDiscussionPoints"),
                .string("decisions"),
                .string("actionItems"),
                .string("deadlines"),
                .string("unresolvedIssues"),
                .string("followUpItems")
            ])
        ])
    }()
}
