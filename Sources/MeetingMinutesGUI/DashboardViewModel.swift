import Combine
import Foundation
import MeetingMinutesIPC

@MainActor
final class DashboardViewModel: ObservableObject {
    @Published private(set) var snapshot: DashboardSnapshot?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isRunningAction = false
    @Published var selectedActivityID: String?
    @Published var filter: ActivityFilter = .all

    let client: MeetingMinutesCLIClient

    init(client: MeetingMinutesCLIClient = MeetingMinutesCLIClient()) {
        self.client = client
    }

    var filteredActivities: [ActivitySnapshot] {
        guard let activities = snapshot?.activities else { return [] }
        switch filter {
        case .all:
            return activities
        case .inProgress:
            return activities.filter {
                ![ActivityStage.completed, .skipped, .failed].contains($0.stage)
            }
        case .completed:
            return activities.filter { $0.stage == .completed || $0.stage == .skipped }
        case .failed:
            return activities.filter { $0.stage == .failed }
        }
    }

    var selectedActivity: ActivitySnapshot? {
        guard let selectedActivityID else { return filteredActivities.first }
        return snapshot?.activities.first { $0.id == selectedActivityID }
    }

    func poll() async {
        while !Task.isCancelled {
            await refresh(showErrors: snapshot == nil)
            do {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            } catch {
                return
            }
        }
    }

    func refresh(showErrors: Bool = true) async {
        do {
            snapshot = try await client.dashboard()
            errorMessage = nil
            if selectedActivityID == nil {
                selectedActivityID = filteredActivities.first?.id
            }
        } catch {
            if showErrors || snapshot == nil {
                errorMessage = safeMessage(error)
            }
        }
    }

    func collectNow() async {
        await runAction {
            try await client.collectNow()
        }
    }

    func retrySelected() async {
        guard let hash = selectedActivity?.retryHash else { return }
        await runAction {
            try await client.retry(hash: hash)
        }
    }

    private func runAction(_ action: () async throws -> Void) async {
        guard !isRunningAction else { return }
        isRunningAction = true
        defer { isRunningAction = false }
        do {
            try await action()
            await refresh()
        } catch {
            errorMessage = safeMessage(error)
        }
    }

    private func safeMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "알 수 없는 오류가 발생했습니다."
    }
}

enum ActivityFilter: String, CaseIterable, Identifiable {
    case all
    case inProgress
    case completed
    case failed

    var id: Self { self }

    var title: String {
        switch self {
        case .all: return "전체"
        case .inProgress: return "진행 중"
        case .completed: return "완료"
        case .failed: return "실패"
        }
    }
}
