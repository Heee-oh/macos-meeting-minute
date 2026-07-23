import Foundation

enum MeetingClassification: String, Codable, CaseIterable {
    case workMeeting
    case mixedWorkAndPrivate
    case nonWorkPrivate
    case insufficientContent
}

enum WorkCategory: String, Codable, CaseIterable {
    case frontend
    case backend
    case infrastructure
    case development
    case productPlanning
    case design
}

struct Deadline: Codable, Equatable {
    let subject: String
    let owner: String?
    let normalizedDate: String?
    let originalExpression: String
}

struct ActionItem: Codable, Equatable {
    let assignee: String
    let task: String
    let deadline: Deadline?
}

struct MeetingMinutes: Codable, Equatable {
    private static let maximumGeneratedItems = 100

    let shouldCreateMinutes: Bool
    let classification: MeetingClassification
    let workCategories: [WorkCategory]
    let skipReason: String?
    let summary: String
    let keyDiscussionPoints: [String]
    let decisions: [String]
    let actionItems: [ActionItem]
    let deadlines: [Deadline]
    let unresolvedIssues: [String]
    let followUpItems: [String]

    var containsWorkContent: Bool {
        shouldCreateMinutes && (
            classification == .workMeeting || classification == .mixedWorkAndPrivate
        )
    }

    func privacySanitized() -> MeetingMinutes {
        guard containsWorkContent else {
            return MeetingMinutes(
                shouldCreateMinutes: false,
                classification: classification,
                workCategories: [],
                skipReason: "업무 관련 내용이 충분하지 않아 회의록 생성을 생략했습니다.",
                summary: "",
                keyDiscussionPoints: [],
                decisions: [],
                actionItems: [],
                deadlines: [],
                unresolvedIssues: [],
                followUpItems: []
            )
        }

        return MeetingMinutes(
            shouldCreateMinutes: true,
            classification: classification,
            workCategories: Array(Set(workCategories)).sorted { $0.rawValue < $1.rawValue },
            skipReason: nil,
            summary: summary.trimmingCharacters(in: .whitespacesAndNewlines),
            keyDiscussionPoints: Array(
                keyDiscussionPoints.nonEmptyTrimmed.prefix(Self.maximumGeneratedItems)
            ),
            decisions: Array(decisions.nonEmptyTrimmed.prefix(Self.maximumGeneratedItems)),
            actionItems: Array(actionItems.filter {
                !$0.assignee.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !$0.task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.prefix(Self.maximumGeneratedItems)),
            deadlines: Array(deadlines.filter {
                !$0.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.prefix(Self.maximumGeneratedItems)),
            unresolvedIssues: Array(
                unresolvedIssues.nonEmptyTrimmed.prefix(Self.maximumGeneratedItems)
            ),
            followUpItems: Array(followUpItems.nonEmptyTrimmed.prefix(Self.maximumGeneratedItems))
        )
    }

    func validate() throws {
        guard containsWorkContent else { return }

        guard !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProcessingError.invalidGeminiResponse("업무 회의 요약이 비어 있습니다.")
        }

        guard !workCategories.isEmpty else {
            throw ProcessingError.invalidGeminiResponse("업무 회의 분류가 비어 있습니다.")
        }
    }
}

private extension Array where Element == String {
    var nonEmptyTrimmed: [String] {
        map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
