import Foundation
import MeetingMinutesIPC

struct NotionPageBuilder {
    private let titleProperty: String
    private let sourceHashProperty: String
    private let additionalProperties: [NotionAdditionalProperty]
    private let encoder = JSONEncoder()

    init(
        titleProperty: String,
        sourceHashProperty: String,
        additionalProperties: [NotionAdditionalProperty] = []
    ) {
        self.titleProperty = titleProperty
        self.sourceHashProperty = sourceHashProperty
        self.additionalProperties = additionalProperties
    }

    func build(
        dataSourceID: String,
        title: String,
        contentHash: String,
        sourceFileName: String = "",
        sourceModificationDate: Date = Date(timeIntervalSince1970: 0),
        minutes: MeetingMinutes
    ) throws -> Data {
        guard minutes.containsWorkContent else {
            throw ProcessingError.invalidGeminiResponse(
                "비업무 녹음은 Notion 페이지로 만들 수 없습니다."
            )
        }

        var blocks: [JSONValue] = []
        appendSection("전체 요약", lines: [minutes.summary], to: &blocks)
        appendTopicDiscussions(minutes.topicDiscussions, to: &blocks)
        appendSection("핵심 논의 사항", lines: minutes.keyDiscussionPoints, to: &blocks)
        appendSection("결정 사항", lines: minutes.decisions, to: &blocks)
        appendSection(
            "담당자별 할 일",
            lines: minutes.actionItems.map(formatActionItem),
            to: &blocks
        )
        appendSection("기한", lines: minutes.deadlines.map(formatDeadline), to: &blocks)
        appendSection("미해결 문제", lines: minutes.unresolvedIssues, to: &blocks)
        appendSection("추가 확인 사항", lines: minutes.followUpItems, to: &blocks)

        guard blocks.count <= 100 else {
            throw ProcessingError.invalidGeminiResponse(
                "회의록이 Notion의 요청당 블록 제한을 초과했습니다."
            )
        }

        let safeTitle = String(title.prefix(1_900))
        var properties: [String: JSONValue] = [
            titleProperty: .object([
                "title": .array([richText(safeTitle)])
            ]),
            sourceHashProperty: .object([
                "rich_text": .array([richText(contentHash)])
            ])
        ]
        for property in additionalProperties {
            guard let value = additionalPropertyValue(
                property,
                sourceFileName: sourceFileName,
                sourceModificationDate: sourceModificationDate
            ) else {
                continue
            }
            properties[property.name] = value
        }

        let body = JSONValue.object([
            "parent": .object([
                "type": .string("data_source_id"),
                "data_source_id": .string(dataSourceID)
            ]),
            "properties": .object(properties),
            "children": .array(blocks)
        ])
        let data = try encoder.encode(body)
        guard data.count <= 500_000 else {
            throw ProcessingError.invalidGeminiResponse(
                "회의록이 Notion의 요청 크기 제한을 초과했습니다."
            )
        }
        return data
    }

    private func appendTopicDiscussions(
        _ discussions: [TopicDiscussion],
        to blocks: inout [JSONValue]
    ) {
        blocks.append(block(type: "heading_2", text: "주제별 상세 논의"))
        guard !discussions.isEmpty else {
            blocks.append(block(type: "paragraph", text: "없음"))
            return
        }

        for discussion in discussions {
            let timeRange = discussion.timeRange.map { " [\($0)]" } ?? ""
            blocks.append(
                block(
                    type: "heading_3",
                    text: String("\(discussion.topic)\(timeRange)".prefix(1_800))
                )
            )

            var sections: [String] = []
            let background = discussion.background.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if !background.isEmpty {
                sections.append("배경 및 문제\n\(background)")
            }
            if !discussion.discussionFlow.isEmpty {
                let flow = discussion.discussionFlow.enumerated()
                    .map { "\($0.offset + 1). \($0.element)" }
                    .joined(separator: "\n")
                sections.append("논의 흐름\n\(flow)")
            }
            if !discussion.viewpoints.isEmpty {
                sections.append(
                    "주요 의견과 근거\n"
                        + discussion.viewpoints.map { "• \($0)" }.joined(separator: "\n")
                )
            }
            if let conclusion = discussion.conclusion?.trimmingCharacters(
                in: .whitespacesAndNewlines
            ), !conclusion.isEmpty {
                sections.append("결론 또는 현재 상태\n\(conclusion)")
            }

            let content = sections.isEmpty ? "상세 내용 없음" : sections.joined(separator: "\n\n")
            for chunk in chunks(content, limit: 1_800) {
                blocks.append(block(type: "paragraph", text: chunk))
            }
        }
    }

    private func additionalPropertyValue(
        _ property: NotionAdditionalProperty,
        sourceFileName: String,
        sourceModificationDate: Date
    ) -> JSONValue? {
        switch property.valueSource {
        case .createdTime:
            // Notion fills created_time properties automatically and rejects explicit values.
            return nil
        case .recordingDate:
            return .object([
                "date": .object([
                    "start": .string(Self.iso8601.string(from: sourceModificationDate))
                ])
            ])
        case .sourceFileName:
            return .object([
                "rich_text": .array([
                    richText(String(sourceFileName.prefix(1_900)))
                ])
            ])
        }
    }

    private func appendSection(
        _ title: String,
        lines: [String],
        to blocks: inout [JSONValue]
    ) {
        blocks.append(block(type: "heading_2", text: title))
        let cleaned = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let content = cleaned.isEmpty
            ? "없음"
            : cleaned.map { "• \($0)" }.joined(separator: "\n")

        for chunk in chunks(content, limit: 1_800) {
            blocks.append(block(type: "paragraph", text: chunk))
        }
    }

    private func block(type: String, text: String) -> JSONValue {
        .object([
            "object": .string("block"),
            "type": .string(type),
            type: .object([
                "rich_text": .array([richText(text)])
            ])
        ])
    }

    private func richText(_ content: String) -> JSONValue {
        .object([
            "type": .string("text"),
            "text": .object([
                "content": .string(content)
            ])
        ])
    }

    private func chunks(_ text: String, limit: Int) -> [String] {
        guard text.count > limit else { return [text] }
        var result: [String] = []
        var start = text.startIndex

        while start < text.endIndex {
            let end = text.index(start, offsetBy: limit, limitedBy: text.endIndex)
                ?? text.endIndex
            result.append(String(text[start..<end]))
            start = end
        }
        return result
    }

    private func formatActionItem(_ item: ActionItem) -> String {
        var text = "[\(item.assignee)] \(item.task)"
        if let deadline = item.deadline {
            text += " — 기한: \(deadlineText(deadline))"
        }
        return text
    }

    private func formatDeadline(_ deadline: Deadline) -> String {
        let owner = deadline.owner.map { "[\($0)] " } ?? ""
        return "\(owner)\(deadline.subject) — \(deadlineText(deadline))"
    }

    private func deadlineText(_ deadline: Deadline) -> String {
        if let normalizedDate = deadline.normalizedDate, !normalizedDate.isEmpty {
            if deadline.originalExpression.isEmpty || deadline.originalExpression == normalizedDate {
                return normalizedDate
            }
            return "\(normalizedDate) (발화: \(deadline.originalExpression))"
        }
        return deadline.originalExpression.isEmpty ? "미정" : deadline.originalExpression
    }

    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}
