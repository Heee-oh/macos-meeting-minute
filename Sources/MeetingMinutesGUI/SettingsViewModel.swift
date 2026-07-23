import AppKit
import Combine
import Foundation

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published private(set) var hasStoredGeminiAPIKey = false
    @Published private(set) var hasStoredNotionAPIKey = false
    @Published private(set) var isLoaded = false
    @Published private(set) var isSaving = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var warningMessage: String?
    @Published private(set) var successMessage: String?
    @Published var geminiAPIKey = ""
    @Published var notionAPIKey = ""
    @Published var notionTargetKind: NotionTargetKind = .dataSource
    @Published var notionTargetID = ""
    @Published var titlePropertyName = "Name"
    @Published var sourceHashPropertyName = "Source Hash"
    @Published var inboxPath = ""

    let configURL: URL

    private let store: GUISettingsStore
    private let folderActionManager: any FolderActionManaging
    private let notionSchemaManager: any NotionSchemaManaging
    private var originalInboxURL: URL?
    private let onSaved: () -> Void

    init(
        configURL: URL,
        store: GUISettingsStore? = nil,
        folderActionManager: any FolderActionManaging = FolderActionManager(),
        notionSchemaManager: any NotionSchemaManaging = NotionSchemaManager(),
        onSaved: @escaping () -> Void = {}
    ) {
        self.configURL = configURL
        self.store = store ?? GUISettingsStore(configURL: configURL)
        self.folderActionManager = folderActionManager
        self.notionSchemaManager = notionSchemaManager
        self.onSaved = onSaved
    }

    func load() {
        guard !isLoaded else { return }
        do {
            apply(try store.load())
            isLoaded = true
        } catch {
            errorMessage = safeMessage(error)
        }
    }

    func chooseInbox() {
        let panel = NSOpenPanel()
        panel.title = "녹음 전용 폴더 선택"
        panel.prompt = "선택"
        panel.message = "이 폴더 바로 아래에 넣은 녹음 파일만 자동 처리합니다."
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if !inboxPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: inboxPath, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        inboxPath = url.standardizedFileURL.path
        clearMessages()
    }

    func save() async {
        guard !isSaving else { return }
        isSaving = true
        clearMessages()
        defer { isSaving = false }

        do {
            let newInbox = URL(fileURLWithPath: inboxPath, isDirectory: true)
            let update = GUISettingsUpdate(
                geminiAPIKeyReplacement: geminiAPIKey,
                notionAPIKeyReplacement: notionAPIKey,
                notionTargetKind: notionTargetKind,
                notionTargetID: notionTargetID,
                titlePropertyName: titlePropertyName,
                sourceHashPropertyName: sourceHashPropertyName,
                inboxURL: newInbox
            )
            let schemaConfiguration = try store.notionSchemaConfiguration(for: update)
            let schemaResult = try await notionSchemaManager.ensureRequiredProperties(
                configuration: schemaConfiguration
            )
            let snapshot = try store.save(update)
            do {
                try await folderActionManager.reconnect(
                    from: originalInboxURL,
                    to: snapshot.inboxURL
                )
                successMessage = "\(schemaResult.summary) 설정 저장과 Folder Action 연결도 완료됐습니다."
            } catch {
                warningMessage = "설정은 저장됐지만 \(safeMessage(error))"
            }
            apply(snapshot)
            geminiAPIKey = ""
            notionAPIKey = ""
            onSaved()
        } catch {
            errorMessage = safeMessage(error)
        }
    }

    func revealConfig() {
        NSWorkspace.shared.activateFileViewerSelecting([configURL])
    }

    private func apply(_ snapshot: GUISettingsSnapshot) {
        hasStoredGeminiAPIKey = snapshot.hasGeminiAPIKey
        hasStoredNotionAPIKey = snapshot.hasNotionAPIKey
        notionTargetKind = snapshot.notionTargetKind
        notionTargetID = snapshot.notionTargetID
        titlePropertyName = snapshot.titlePropertyName
        sourceHashPropertyName = snapshot.sourceHashPropertyName
        inboxPath = snapshot.inboxURL.path
        originalInboxURL = snapshot.inboxURL
    }

    private func clearMessages() {
        errorMessage = nil
        warningMessage = nil
        successMessage = nil
    }

    private func safeMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "설정을 처리하지 못했습니다."
    }
}
