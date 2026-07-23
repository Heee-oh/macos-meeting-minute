import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: SettingsViewModel

    init(configURL: URL, onSaved: @escaping () -> Void) {
        _model = StateObject(
            wrappedValue: SettingsViewModel(configURL: configURL, onSaved: onSaved)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Gemini") {
                    SecureField(
                        model.hasStoredGeminiAPIKey
                            ? "저장됨 · 변경할 때만 새 키 입력"
                            : "API 키 입력",
                        text: $model.geminiAPIKey
                    )
                    storedLabel(isStored: model.hasStoredGeminiAPIKey)
                }

                Section("Notion") {
                    SecureField(
                        model.hasStoredNotionAPIKey
                            ? "저장됨 · 변경할 때만 새 토큰 입력"
                            : "Integration 토큰 입력",
                        text: $model.notionAPIKey
                    )
                    storedLabel(isStored: model.hasStoredNotionAPIKey)

                    Picker("대상 종류", selection: $model.notionTargetKind) {
                        ForEach(NotionTargetKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("Notion ID", text: $model.notionTargetID)
                        .textFieldStyle(.roundedBorder)
                    Text("일반 페이지 ID가 아닌 실제 데이터 소스 또는 데이터베이스 ID를 입력하세요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("제목(Title) 속성 이름", text: $model.titlePropertyName)
                        .textFieldStyle(.roundedBorder)
                    TextField(
                        "중복 방지(Rich text) 속성 이름",
                        text: $model.sourceHashPropertyName
                    )
                    .textFieldStyle(.roundedBorder)
                    Text("저장하면 기존 Title 속성을 지정한 이름으로 맞추고, Rich text 속성이 없으면 추가합니다. 다른 타입의 기존 속성은 자동 변환하지 않습니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("녹음 폴더") {
                    HStack {
                        TextField("폴더 경로", text: $model.inboxPath)
                            .textFieldStyle(.roundedBorder)
                        Button("선택…") {
                            model.chooseInbox()
                        }
                    }
                    Text("선택한 폴더에 처리용 하위 폴더를 만들고 Folder Action을 연결합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Text("API 키는 기존 config.json에 권한 600으로 저장합니다. 키 입력칸을 비워두면 저장된 값을 유지하며 화면에는 다시 표시하지 않습니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("설정 파일 위치 보기") {
                        model.revealConfig()
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                if let errorMessage = model.errorMessage {
                    statusLabel(errorMessage, symbol: "xmark.circle.fill", color: .red)
                } else if let warningMessage = model.warningMessage {
                    statusLabel(
                        warningMessage,
                        symbol: "exclamationmark.triangle.fill",
                        color: .orange
                    )
                } else if let successMessage = model.successMessage {
                    statusLabel(successMessage, symbol: "checkmark.circle.fill", color: .green)
                }

                HStack {
                    Spacer()
                    Button("닫기") { dismiss() }
                    Button("저장 및 적용") {
                        Task { await model.save() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.isLoaded || model.isSaving)
                }
            }
            .padding()
        }
        .frame(width: 660, height: 650)
        .task { model.load() }
    }

    @ViewBuilder
    private func storedLabel(isStored: Bool) -> some View {
        if isStored {
            Label("안전하게 저장된 값이 있습니다.", systemImage: "checkmark.shield.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func statusLabel(_ text: String, symbol: String, color: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
