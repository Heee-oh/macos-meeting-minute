import Foundation

struct GeneratedMeetingMinutes {
    let minutes: MeetingMinutes
    let model: String
}

protocol GeminiService {
    func generateMinutes(
        audioURL: URL,
        audioFormat: AudioFormat,
        prompt: String
    ) async throws -> GeneratedMeetingMinutes
}

struct GeminiClient: GeminiService {
    private let apiKey: String
    private let modelCandidates: [String]
    private let requestTimeout: TimeInterval
    private let processingTimeout: TimeInterval
    private let httpClient: HTTPClient
    private let retryPolicy: RetryPolicy
    private let audioChunker: AudioChunker
    private let encoder = JSONEncoder()
    private let decoder: JSONDecoder

    init(
        config: AppConfig.Gemini,
        httpClient: HTTPClient,
        retryPolicy: RetryPolicy,
        audioChunker: AudioChunker = AudioChunker()
    ) {
        self.apiKey = config.apiKey
        self.modelCandidates = [config.model] + config.fallbackModels
        self.requestTimeout = config.requestTimeoutSeconds
        self.processingTimeout = config.fileProcessingTimeoutSeconds
        self.httpClient = httpClient
        self.retryPolicy = retryPolicy
        self.audioChunker = audioChunker

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
    }

    func generateMinutes(
        audioURL: URL,
        audioFormat: AudioFormat,
        prompt: String
    ) async throws -> GeneratedMeetingMinutes {
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProcessingError.invalidConfiguration("회의록 프롬프트가 비어 있습니다.")
        }

        let batch = await audioChunker.prepare(url: audioURL, format: audioFormat)
        defer { batch.cleanup() }

        if batch.chunks.count == 1 {
            let generated = try await generateChunk(
                batch.chunks[0],
                prompt: prompt,
                startingModelIndex: 0
            )
            let minutes = generated.minutes.privacySanitized()
            try minutes.validate()
            return GeneratedMeetingMinutes(minutes: minutes, model: generated.model)
        }

        var segmentResults: [MeetingMinutes] = []
        var usedModels: [String] = []
        var modelIndex = 0
        for (index, chunk) in batch.chunks.enumerated() {
            let generated = try await generateChunk(
                chunk,
                prompt: segmentPrompt(
                    basePrompt: prompt,
                    chunk: chunk,
                    index: index,
                    total: batch.chunks.count
                ),
                startingModelIndex: modelIndex
            )
            modelIndex = generated.modelIndex
            appendUnique(generated.model, to: &usedModels)

            let minutes = generated.minutes.privacySanitized()
            try minutes.validate()
            segmentResults.append(minutes)
        }

        let segmentData = try encoder.encode(segmentResults)
        guard let segmentJSON = String(data: segmentData, encoding: .utf8) else {
            throw ProcessingError.invalidGeminiResponse("구간별 회의록을 병합할 수 없습니다.")
        }
        let merged = try await createInteraction(
            input: [
                .object([
                    "type": .string("text"),
                    "text": .string(
                        mergePrompt(basePrompt: prompt, segmentJSON: segmentJSON)
                    )
                ])
            ],
            startingModelIndex: modelIndex
        )
        appendUnique(merged.model, to: &usedModels)
        let minutes = merged.minutes.privacySanitized()
        try minutes.validate()
        return GeneratedMeetingMinutes(
            minutes: minutes,
            model: usedModels.joined(separator: ", ")
        )
    }

    private func generateChunk(
        _ chunk: AudioChunk,
        prompt: String,
        startingModelIndex: Int
    ) async throws -> InteractionResult {
        let uploadedFile = try await upload(chunk.url, format: chunk.format)

        do {
            let activeFile = try await waitUntilActive(uploadedFile)
            let result = try await createInteraction(
                input: [
                    .object([
                        "type": .string("audio"),
                        "uri": .string(activeFile.uri),
                        "mime_type": .string(activeFile.mimeType)
                    ]),
                    .object([
                        "type": .string("text"),
                        "text": .string(prompt)
                    ])
                ],
                startingModelIndex: startingModelIndex
            )
            try? await delete(file: activeFile)
            return result
        } catch {
            try? await delete(file: uploadedFile)
            throw error
        }
    }

    private func appendUnique(_ model: String, to models: inout [String]) {
        if !models.contains(model) {
            models.append(model)
        }
    }

    private func segmentPrompt(
        basePrompt: String,
        chunk: AudioChunk,
        index: Int,
        total: Int
    ) -> String {
        let start = Self.timestamp(chunk.startSeconds)
        let end = Self.timestamp(chunk.endSeconds)
        return """
        \(basePrompt)

        [장시간 회의 구간 분석]
        이 음성은 전체 회의를 30분 단위로 나눈 \(index + 1)/\(total) 구간이며,
        전체 기준 시간은 \(start)~\(end)입니다.
        이 구간에서 실제로 나온 업무 주제, 발언 흐름, 서로 다른 의견과 근거, 우려,
        대안 비교, 결정 및 미해결 사항을 누락하지 말고 상세히 추출하세요.
        결론이 뒤 구간에서 바뀔 수 있으므로 이 구간에서 확정되지 않은 내용을 확정으로
        표현하지 마세요. timeRange는 전체 회의 기준 시각으로 기록하세요.
        """
    }

    private func mergePrompt(basePrompt: String, segmentJSON: String) -> String {
        """
        \(basePrompt)

        [장시간 회의 최종 병합]
        아래 JSON 배열은 같은 회의를 30분 단위로 분석한 순서별 중간 결과입니다.
        이를 단순 축약하지 말고 하나의 상세 회의록으로 통합하세요.

        - 동일 주제가 여러 구간에 걸치면 하나의 topicDiscussion으로 연결하되,
          제안, 질문, 반론, 대안 비교, 의견 변화, 최종 상태의 시간 순서를 보존합니다.
        - 서로 다른 의견과 각각의 근거·우려를 삭제하지 않습니다.
        - 앞 구간의 잠정 결론이 뒤 구간에서 변경되면 변경 과정과 최종 결론을 함께 씁니다.
        - 중복 표현만 합치고, 고유한 논점이나 예외 조건은 생략하지 않습니다.
        - 전체 요약은 회의 목적과 주요 논의의 전개, 결정, 남은 쟁점이 충분히 드러나게
          여러 문장으로 작성합니다.
        - 담당자, 결정, 기한은 구간 결과에 명시된 경우에만 확정합니다.

        [구간별 중간 결과 JSON]
        \(segmentJSON)
        """
    }

    private static func timestamp(_ seconds: TimeInterval) -> String {
        let totalSeconds = max(0, Int(seconds.rounded()))
        return String(
            format: "%02d:%02d:%02d",
            totalSeconds / 3_600,
            (totalSeconds % 3_600) / 60,
            totalSeconds % 60
        )
    }

    private struct InteractionResult {
        let minutes: MeetingMinutes
        let model: String
        let modelIndex: Int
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

    private func createInteraction(
        input: [JSONValue],
        startingModelIndex: Int
    ) async throws -> InteractionResult {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
        let firstModelIndex = min(
            max(startingModelIndex, 0),
            max(modelCandidates.count - 1, 0)
        )

        for modelIndex in firstModelIndex..<modelCandidates.count {
            let model = modelCandidates[modelIndex]
            var request = URLRequest(url: url, timeoutInterval: requestTimeout)
            request.httpMethod = "POST"
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try encoder.encode(
                JSONValue.object([
                    "model": .string(model),
                    "input": .array(input),
                    "response_format": .object([
                        "type": .string("text"),
                        "mime_type": .string("application/json"),
                        "schema": Self.minutesSchema
                    ])
                ])
            )

            do {
                let data = try await retryPolicy.execute {
                    let result = try await httpClient.data(for: request)
                    return try HTTPResponseValidator.validate(result, service: "Gemini")
                }
                let interaction = try decoder.decode(GeminiInteractionResponse.self, from: data)
                guard let text = interaction.resolvedText,
                      let jsonData = text.data(using: .utf8) else {
                    throw ProcessingError.invalidGeminiResponse(
                        "Gemini 응답에 JSON 결과가 없습니다."
                    )
                }
                return InteractionResult(
                    minutes: try JSONDecoder().decode(MeetingMinutes.self, from: jsonData),
                    model: model,
                    modelIndex: modelIndex
                )
            } catch {
                if isQuotaExhaustion(error), modelIndex + 1 < modelCandidates.count {
                    continue
                }
                if error is DecodingError {
                    throw ProcessingError.invalidGeminiResponse(
                        "Gemini 회의록 JSON을 해석할 수 없습니다."
                    )
                }
                throw error
            }
        }

        throw ProcessingError.remoteService(
            service: "Gemini",
            statusCode: 429,
            retryable: true
        )
    }

    private func isQuotaExhaustion(_ error: Error) -> Bool {
        if let remoteError = error as? RemoteAPIError {
            return remoteError.statusCode == 429
        }
        if case ProcessingError.remoteService(_, let statusCode, _) = error {
            return statusCode == 429
        }
        return false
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

    static let minutesSchema: JSONValue = {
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
            "items": .object(["type": .string("string")])
        ])
        let topicDiscussion: JSONValue = .object([
            "type": .string("object"),
            "additionalProperties": .bool(false),
            "properties": .object([
                "topic": .object(["type": .string("string")]),
                "timeRange": nullableString,
                "background": .object(["type": .string("string")]),
                "discussionFlow": stringArray,
                "viewpoints": stringArray,
                "conclusion": nullableString
            ]),
            "required": .array([
                .string("topic"),
                .string("timeRange"),
                .string("background"),
                .string("discussionFlow"),
                .string("viewpoints"),
                .string("conclusion")
            ])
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
                    ])
                ]),
                "skipReason": nullableString,
                "summary": .object(["type": .string("string")]),
                "topicDiscussions": .object([
                    "type": .string("array"),
                    "items": topicDiscussion
                ]),
                "keyDiscussionPoints": stringArray,
                "decisions": stringArray,
                "actionItems": .object([
                    "type": .string("array"),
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
                .string("topicDiscussions"),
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
