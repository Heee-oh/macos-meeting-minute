import AppKit
import MeetingMinutesIPC
import SwiftUI

struct DashboardView: View {
    @StateObject private var model = DashboardViewModel()
    @State private var isShowingSettings = false

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 300, ideal: 350)
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("새로고침", systemImage: "arrow.clockwise")
                }
                .disabled(model.isRunningAction)

                Button {
                    Task { await model.collectNow() }
                } label: {
                    Label("지금 수집", systemImage: "waveform.badge.plus")
                }
                .disabled(model.isRunningAction)

                Button {
                    isShowingSettings = true
                } label: {
                    Label("설정", systemImage: "gearshape")
                }
            }
        }
        .task { await model.poll() }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView(configURL: model.client.locations.configURL) {
                Task { await model.refresh() }
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            summary
                .padding()

            Picker("표시", selection: $model.filter) {
                ForEach(ActivityFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)

            if let errorMessage = model.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }

            List(model.filteredActivities, selection: $model.selectedActivityID) { activity in
                ActivityRow(activity: activity)
                    .tag(activity.id)
            }
            .overlay {
                if model.filteredActivities.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "tray")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("표시할 기록이 없습니다.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var summary: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                SummaryBadge(
                    value: model.snapshot?.inProgressCount ?? 0,
                    label: "진행",
                    color: .blue
                )
                SummaryBadge(
                    value: model.snapshot?.completedCount ?? 0,
                    label: "완료",
                    color: .green
                )
                SummaryBadge(
                    value: model.snapshot?.failedCount ?? 0,
                    label: "실패",
                    color: .red
                )
            }
            if let folderName = model.snapshot?.collectorFolderName {
                Label("Voice Memos 폴더: \(folderName)", systemImage: "folder.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if model.snapshot != nil {
                Label("Voice Memos 전체 녹음 수집", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let activity = model.selectedActivity {
            ActivityDetail(
                activity: activity,
                isRunningAction: model.isRunningAction,
                retry: { Task { await model.retrySelected() } }
            )
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("왼쪽에서 회의 기록을 선택하세요.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SummaryBadge: View {
    let value: Int
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value.formatted())
                .font(.title2.bold())
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct ActivityRow: View {
    let activity: ActivitySnapshot

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: activity.stage.symbolName)
                .foregroundStyle(activity.stage.color)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(activity.title)
                    .lineLimit(1)
                HStack {
                    Text(activity.stage.title)
                    Text("·")
                    Text(activity.updatedAt, style: .relative)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }
}

private struct ActivityDetail: View {
    let activity: ActivitySnapshot
    let isRunningAction: Bool
    let retry: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(activity.title)
                        .font(.largeTitle.bold())
                    Label(activity.stage.title, systemImage: activity.stage.symbolName)
                        .foregroundStyle(activity.stage.color)
                }

                ProgressView(
                    value: Double(activity.stage.progressStep),
                    total: 5
                )
                .tint(activity.stage.color)

                VStack(alignment: .leading, spacing: 12) {
                    DetailRow(label: "시작", value: activity.createdAt.formatted())
                    DetailRow(label: "최근 변경", value: activity.updatedAt.formatted())
                    DetailRow(
                        label: "입력",
                        value: activity.source == .voiceMemo ? "Voice Memos" : "수동 파일"
                    )
                }

                if let errorMessage = activity.errorMessage {
                    GroupBox("오류") {
                        Text(errorMessage)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(.red)
                            .padding(.vertical, 4)
                    }
                }

                HStack {
                    if activity.retryable {
                        Button("다시 시도", action: retry)
                            .disabled(isRunningAction)
                    }
                    if let notionURL = activity.notionURL,
                       let url = URL(string: notionURL) {
                        Button("Notion에서 열기") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            .padding(32)
            .frame(maxWidth: 720, alignment: .leading)
        }
    }
}

private struct DetailRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)
            Text(value)
        }
    }
}

private extension ActivityStage {
    var title: String {
        switch self {
        case .collectionPending: return "녹음 완료 확인 중"
        case .queued: return "처리 대기"
        case .geminiProcessing: return "Gemini 처리 중"
        case .notionRegistration: return "Notion 등록 중"
        case .completed: return "완료"
        case .skipped: return "비업무 생략"
        case .failed: return "실패"
        }
    }

    var symbolName: String {
        switch self {
        case .collectionPending: return "waveform"
        case .queued: return "clock"
        case .geminiProcessing: return "sparkles"
        case .notionRegistration: return "arrow.up.doc"
        case .completed: return "checkmark.circle.fill"
        case .skipped: return "minus.circle"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .completed: return .green
        case .failed: return .red
        case .skipped: return .secondary
        default: return .blue
        }
    }
}
