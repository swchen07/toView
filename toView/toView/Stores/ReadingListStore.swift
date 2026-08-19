import AppKit
import Combine
import Foundation

@MainActor
final class ReadingListStore: ObservableObject {
    enum ExportKind: String, CaseIterable, Identifiable {
        case json
        case markdown

        var id: Self { self }

        var title: String {
            switch self {
            case .json: "JSON"
            case .markdown: "Markdown"
            }
        }

        var filenameExtension: String {
            switch self {
            case .json: "json"
            case .markdown: "md"
            }
        }
    }

    @Published private(set) var pendingPages: [SavedPage] = []
    @Published private(set) var archivedPages: [SavedPage] = []
    @Published private(set) var tags: [PageTag] = []
    @Published private(set) var pendingCount = 0
    @Published private(set) var isLoading = false
    @Published private(set) var isPerformingAction = false
    @Published private(set) var startupError: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastExportURL: URL?

    let databaseURL: URL?

    private let repository: SQLiteSavedPageRepository?

    init(
        repository: SQLiteSavedPageRepository,
        databaseURL: URL? = nil,
        startupError: String? = nil
    ) {
        self.repository = repository
        self.databaseURL = databaseURL
        self.startupError = startupError
    }

    private init(startupError: String) {
        repository = nil
        databaseURL = nil
        self.startupError = startupError
    }

    static var defaultDatabaseURL: URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        return applicationSupport
            .appendingPathComponent("toView", isDirectory: true)
            .appendingPathComponent("toView.sqlite3", isDirectory: false)
    }

    static func live(fileManager: FileManager = .default) -> ReadingListStore {
        let primaryURL = defaultDatabaseURL

        do {
            try fileManager.createDirectory(
                at: primaryURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let repository = try SQLiteSavedPageRepository(databaseURL: primaryURL)
            return ReadingListStore(repository: repository, databaseURL: primaryURL)
        } catch {
            let primaryError = error.localizedDescription
            let fallbackURL = fileManager.temporaryDirectory
                .appendingPathComponent("toView-fallback-\(UUID().uuidString).sqlite3")

            do {
                let fallbackRepository = try SQLiteSavedPageRepository(databaseURL: fallbackURL)
                return ReadingListStore(
                    repository: fallbackRepository,
                    databaseURL: fallbackURL,
                    startupError: "无法打开本地资料库，当前会话正在使用临时数据库。退出 App 后临时数据可能丢失。\n\(primaryError)"
                )
            } catch {
                return ReadingListStore(
                    startupError: "无法打开本地资料库，也无法创建临时数据库。\n\(primaryError)\n\(error.localizedDescription)"
                )
            }
        }
    }

    func reload() async {
        guard let repository else { return }

        isLoading = true
        defer { isLoading = false }

        do {
            async let pending = repository.pages(status: .pending)
            async let archived = repository.pages(status: .archived)
            async let tags = repository.tags()
            async let count = repository.pendingCount()

            let (newPendingPages, newArchivedPages, newTags, newPendingCount) = try await (
                pending,
                archived,
                tags,
                count
            )

            pendingPages = newPendingPages
            archivedPages = newArchivedPages
            self.tags = newTags
            pendingCount = newPendingCount
        } catch {
            present(error, action: "刷新资料库")
        }
    }

    func handleBridgeRequest(_ request: LocalBridgeRequest) async throws -> LocalBridgeResponse {
        guard request.command == "savePage" else {
            throw LocalBridgeServerError.unsupportedCommand(request.command)
        }

        guard let page = request.page else {
            throw LocalBridgeServerError.missingPage
        }

        guard
            let url = URL(string: page.url),
            let scheme = url.scheme?.lowercased(),
            (scheme == "http" || scheme == "https"),
            url.host != nil
        else {
            throw LocalBridgeServerError.unsupportedURL
        }

        guard let sourceBrowser = SourceBrowser(rawValue: page.sourceBrowser) else {
            throw LocalBridgeServerError.unsupportedBrowser(page.sourceBrowser)
        }

        guard let repository else {
            throw ReadingListStoreError.repositoryUnavailable(startupError ?? "资料库当前不可用")
        }

        let draft = SavedPageDraft(
            url: page.url,
            title: page.title,
            faviconURL: page.faviconURL,
            sourceBrowser: sourceBrowser
        )
        let result = try await repository.save(draft)
        await reload()
        return .saved(wasExisting: result.wasExisting)
    }

    @discardableResult
    func open(_ page: SavedPage, archiveAfterOpening: Bool = false) async -> Bool {
        guard
            let url = URL(string: page.url),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else {
            errorMessage = "这个记录不是可打开的 HTTP 或 HTTPS 网页。"
            return false
        }

        guard NSWorkspace.shared.open(url) else {
            errorMessage = "无法使用默认浏览器打开此网页。"
            return false
        }

        guard let repository else { return true }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            _ = try await repository.markOpened(id: page.id)
            if archiveAfterOpening {
                _ = try await repository.archive(id: page.id)
            }
            await reload()
            return true
        } catch {
            present(error, action: archiveAfterOpening ? "记录打开并归档" : "记录打开时间")
            await reload()
            return true
        }
    }

    func archive(ids: Set<SavedPage.ID>) async {
        await mutate(ids: ids, action: "归档网页") { repository, id in
            _ = try await repository.archive(id: id)
        }
    }

    func restore(ids: Set<SavedPage.ID>) async {
        await mutate(ids: ids, action: "恢复网页") { repository, id in
            _ = try await repository.restore(id: id)
        }
    }

    func delete(ids: Set<SavedPage.ID>) async {
        await mutate(ids: ids, action: "删除网页") { repository, id in
            _ = try await repository.delete(id: id)
        }
    }

    @discardableResult
    func saveMetadata(
        pageID: SavedPage.ID,
        note: String,
        tagIDs: Set<PageTag.ID>
    ) async -> Bool {
        guard let repository else {
            errorMessage = startupError ?? "资料库当前不可用。"
            return false
        }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            guard try await repository.updateMetadata(
                pageID: pageID,
                note: note,
                tagIDs: tagIDs
            ) != nil else {
                errorMessage = "保存网页信息失败：找不到这条网页记录。"
                return false
            }
            await reload()
            return true
        } catch {
            present(error, action: "保存网页信息")
            return false
        }
    }

    @discardableResult
    func createTag(name: String) async -> PageTag? {
        guard let repository else {
            errorMessage = startupError ?? "资料库当前不可用。"
            return nil
        }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            let tag = try await repository.createTag(name: name)
            await reload()
            return tag
        } catch {
            present(error, action: "新建标签")
            return nil
        }
    }

    @discardableResult
    func renameTag(id: PageTag.ID, name: String) async -> PageTag? {
        guard let repository else {
            errorMessage = startupError ?? "资料库当前不可用。"
            return nil
        }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            guard let tag = try await repository.renameTag(id: id, name: name) else {
                errorMessage = "重命名标签失败：找不到这个标签。"
                return nil
            }
            await reload()
            return tag
        } catch {
            present(error, action: "重命名标签")
            return nil
        }
    }

    @discardableResult
    func deleteTag(id: PageTag.ID) async -> Bool {
        guard let repository else {
            errorMessage = startupError ?? "资料库当前不可用。"
            return false
        }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            guard try await repository.deleteTag(id: id) else {
                errorMessage = "删除标签失败：找不到这个标签。"
                return false
            }
            await reload()
            return true
        } catch {
            present(error, action: "删除标签")
            return false
        }
    }

    func usageCount(for tagID: PageTag.ID) -> Int {
        (pendingPages + archivedPages).reduce(into: 0) { count, page in
            if page.tags.contains(where: { $0.id == tagID }) {
                count += 1
            }
        }
    }

    func export(_ kind: ExportKind, to destinationURL: URL) async {
        guard let repository else {
            errorMessage = startupError ?? "资料库当前不可用。"
            return
        }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            let pages = try await repository.pages()
            switch kind {
            case .json:
                try LibraryExporter.export(pages, format: .json, to: destinationURL)
            case .markdown:
                try LibraryExporter.export(pages, format: .markdown, to: destinationURL)
            }
            lastExportURL = destinationURL
        } catch {
            present(error, action: "导出资料库")
        }
    }

    func clearError() {
        errorMessage = nil
    }

    func clearExportNotice() {
        lastExportURL = nil
    }

    func reportBridgeStartupError(_ error: Error) {
        errorMessage = "Safari 扩展通信服务启动失败：\(error.localizedDescription)"
    }

    private func mutate(
        ids: Set<SavedPage.ID>,
        action: String,
        operation: (SQLiteSavedPageRepository, SavedPage.ID) async throws -> Void
    ) async {
        guard !ids.isEmpty else { return }
        guard let repository else {
            errorMessage = startupError ?? "资料库当前不可用。"
            return
        }

        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            for id in ids {
                try await operation(repository, id)
            }
        } catch {
            present(error, action: action)
        }

        await reload()
    }

    private func present(_ error: Error, action: String) {
        errorMessage = "\(action)失败：\(error.localizedDescription)"
    }
}

private enum ReadingListStoreError: LocalizedError {
    case repositoryUnavailable(String)

    var errorDescription: String? {
        switch self {
        case let .repositoryUnavailable(message): message
        }
    }
}
