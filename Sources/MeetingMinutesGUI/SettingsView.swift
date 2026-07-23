import MeetingMinutesIPC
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

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach($model.additionalProperties) { $property in
                            HStack {
                                TextField("추가 속성 이름", text: $property.name)
                                    .textFieldStyle(.roundedBorder)
                                Picker("값", selection: $property.valueSource) {
                                    ForEach(NotionPropertyValueSource.allCases, id: \.self) {
                                        Text($0.title).tag($0)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 210)
                                Button {
                                    model.removeNotionProperty(id: property.id)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("추가 속성 삭제")
                            }
                        }

                        Button {
                            model.addNotionProperty()
                        } label: {
                            Label("속성 추가", systemImage: "plus")
                        }
                        .disabled(model.additionalProperties.count >= 20)
                    }

                    Text("저장하면 Title 이름을 맞추고 필요한 속성을 추가합니다. 생성 날짜는 Notion이 자동 입력하며, 회의 날짜와 원본 파일명은 새 회의록 페이지에 기록됩니다. 기존 속성의 타입은 자동 변환하지 않습니다.")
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
        .frame(width: 720, height: 760)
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
