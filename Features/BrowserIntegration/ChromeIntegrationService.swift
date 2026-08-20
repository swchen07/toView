import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation

@MainActor
final class ChromeIntegrationService: ObservableObject {
    enum State: Equatable {
        case checking
        case chromeNotInstalled
        case needsAppInstall
        case needsSetup
        case ready
        case error(String)

        var title: String {
            switch self {
            case .checking: "正在检查…"
            case .chromeNotInstalled: "未安装 Google Chrome"
            case .needsAppInstall: "请先安装 toView App"
            case .needsSetup: "尚未配置"
            case .ready: "已准备"
            case .error: "配置异常"
            }
        }

        var detail: String {
            switch self {
            case .checking:
                "正在检查 Chrome 和本机通信组件。"
            case .chromeNotInstalled:
                "系统中没有检测到 Google Chrome。"
            case .needsAppInstall:
                "请先将 toView.app 放入“应用程序”文件夹，并重新打开 App。"
            case .needsSetup:
                "点击准备按钮，选择 Chrome 数据文件夹并准备或更新安装文件。"
            case .ready:
                "安装文件与本机通信组件均已就绪。"
            case let .error(message):
                message
            }
        }

        var systemImage: String {
            switch self {
            case .checking: "arrow.triangle.2.circlepath"
            case .chromeNotInstalled: "questionmark.app"
            case .needsAppInstall: "arrow.down.app"
            case .needsSetup: "puzzlepiece.extension"
            case .ready: "checkmark.circle.fill"
            case .error: "exclamationmark.triangle.fill"
            }
        }
    }

    static let hostName = "com.shawn.toview"
    static let extensionID = "keomhhohkangagccblehikpibokodglf"
    static let allowedOrigin = "chrome-extension://\(extensionID)/"

    @Published private(set) var state: State = .checking
    @Published private(set) var isWorking = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var extensionDirectoryURL: URL?
    @Published private(set) var chromeApplicationURL: URL?

    private static let bookmarkKey = "ChromeIntegrationService.chromeRootBookmark"
    private static let chromeBundleIdentifier = "com.google.Chrome"
    private static let appBundleIdentifier = "com.shawn.toview"
    private static let extensionDirectoryName = "toView-Unpacked"
    private static let ownershipMarkerName = ".toview-extension-id"
    private static let safariExtensionBundleIdentifier = "com.shawn.toview.Extension"
    private static let requiredResourceNames = [
        "manifest.json",
        "popup.js",
        "popup.html",
        "popup.css",
        "icon-16.png",
        "icon-19.png",
        "icon-32.png",
        "icon-38.png",
        "icon-48.png",
        "icon-64.png",
        "icon-96.png",
        "icon-128.png",
        "icon-256.png",
        "icon-512.png"
    ]
    private static let expectedManifestKey = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAngZZ8NOxpJzrWtCjyvtg5pFP0kPWFa8lLNkqwoA/KxpCZcq2qD1+RiGABSh6IChFJWe4WYK3+WCYy8HrV4eWogPfw6DJX+k+jt0D8yY6vsKGcWepnDh9ytaVXhGyByRitqKFo/Sy7zf2Rcq8wVsSiPnmxHvqLWwCIc2ZKLbaIyy8VZdKK3Ydx4KCp0qnqCgMV54I3o6CbIjjDroRu9FxVM1hGBV5Q/us1XlIfCNrq8VUv8bUbhnUtb4ozHc7VnOPXeN7JLwQsFJLwrKha2dasExOip4Wn65zBNOpOZ9x264xBXEuxlHoJDwTgNXChCbReqoyJH24rhE16oOoR85hrQIDAQAB"

    private let fileManager: FileManager
    private let defaults: UserDefaults

    init(fileManager: FileManager = .default, defaults: UserDefaults = .standard) {
        self.fileManager = fileManager
        self.defaults = defaults
    }

    func refresh() {
        state = .checking
        errorMessage = nil
        extensionDirectoryURL = nil

        guard let chromeURL = detectedChromeApplicationURL() else {
            chromeApplicationURL = nil
            state = .chromeNotInstalled
            return
        }
        chromeApplicationURL = chromeURL

        guard isValidInstalledHost else {
            state = .needsAppInstall
            return
        }

        let bookmark: (url: URL, isStale: Bool)
        do {
            guard let resolvedBookmark = try resolveBookmarkedChromeRoot() else {
                state = .needsSetup
                return
            }
            bookmark = resolvedBookmark
        } catch {
            // Ad-hoc builds can lose bookmark access after an app update because
            // their signing identity changes. Fall back to a fresh user grant.
            defaults.removeObject(forKey: Self.bookmarkKey)
            state = .needsSetup
            return
        }

        do {
            let bookmarkedURL = bookmark.url
            let didStartAccess = bookmarkedURL.startAccessingSecurityScopedResource()
            guard didStartAccess else {
                defaults.removeObject(forKey: Self.bookmarkKey)
                state = .needsSetup
                return
            }
            defer { bookmarkedURL.stopAccessingSecurityScopedResource() }

            try validateChromeRoot(bookmarkedURL)
            if bookmark.isStale {
                try saveBookmark(for: bookmarkedURL)
            }

            let rootURL = canonicalURL(bookmarkedURL)
            let resources = try embeddedExtensionResources()
            let extensionURL = rootURL.appendingPathComponent(
                Self.extensionDirectoryName,
                isDirectory: true
            )
            let hostManifestURL = nativeHostManifestURL(in: rootURL)

            if try isPreparedExtension(at: extensionURL),
               try installedExtensionMatchesEmbeddedResources(
                   at: extensionURL,
                   resources: resources
               ),
               try isValidNativeHostManifest(at: hostManifestURL) {
                extensionDirectoryURL = extensionURL
                state = .ready
            } else {
                state = .needsSetup
            }
        } catch {
            fail(error)
        }
    }

    @discardableResult
    func prepareChrome() -> Bool {
        guard !isWorking else { return false }

        isWorking = true
        errorMessage = nil
        state = .checking
        defer { isWorking = false }

        guard let chromeURL = detectedChromeApplicationURL() else {
            chromeApplicationURL = nil
            state = .chromeNotInstalled
            return false
        }
        chromeApplicationURL = chromeURL

        guard isValidInstalledHost else {
            state = .needsAppInstall
            return false
        }

        var selectedURL: URL
        var selectedFromBookmark = false
        do {
            if let bookmark = try resolveBookmarkedChromeRoot() {
                selectedURL = bookmark.url
                selectedFromBookmark = true
            } else {
                guard let chosenURL = chooseChromeRoot() else {
                    refresh()
                    return false
                }
                selectedURL = chosenURL
            }
        } catch {
            defaults.removeObject(forKey: Self.bookmarkKey)
            guard let chosenURL = chooseChromeRoot() else {
                refresh()
                return false
            }
            selectedURL = chosenURL
        }

        var didStartAccess = selectedURL.startAccessingSecurityScopedResource()
        if selectedFromBookmark && !didStartAccess {
            defaults.removeObject(forKey: Self.bookmarkKey)
            guard let chosenURL = chooseChromeRoot() else {
                state = .needsSetup
                return false
            }
            selectedURL = chosenURL
            didStartAccess = selectedURL.startAccessingSecurityScopedResource()
        }
        // A URL returned directly by NSOpenPanel already carries temporary
        // Powerbox access; startAccessing can legitimately return false there.
        defer {
            if didStartAccess { selectedURL.stopAccessingSecurityScopedResource() }
        }

        do {
            try validateChromeRoot(selectedURL)
            let bookmarkData = try selectedURL.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            let rootURL = canonicalURL(selectedURL)
            let resources = try embeddedExtensionResources()
            try installExtension(resources, in: rootURL)
            try installNativeHostManifest(in: rootURL)

            defaults.set(bookmarkData, forKey: Self.bookmarkKey)
            let installedExtensionURL = rootURL.appendingPathComponent(
                Self.extensionDirectoryName,
                isDirectory: true
            )
            extensionDirectoryURL = installedExtensionURL
            state = .ready
            return true
        } catch {
            fail(error)
            return false
        }
    }

    func openChromeForExtensionsSetup() {
        errorMessage = nil
        guard let chromeApplicationURL else {
            let message = "无法打开 Google Chrome：尚未检测到应用。"
            errorMessage = message
            if state != .ready { state = .chromeNotInstalled }
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(
            at: chromeApplicationURL,
            configuration: configuration
        ) { [weak self] _, error in
            guard let error else { return }
            let detail = error.localizedDescription
            Task { @MainActor [weak self] in
                self?.errorMessage = "无法打开 Google Chrome：\(detail)"
            }
        }
    }

    func revealExtensionDirectory() {
        guard let extensionDirectoryURL,
              isDirectory(at: extensionDirectoryURL),
              !isSymbolicLink(at: extensionDirectoryURL)
        else {
            errorMessage = "扩展目录尚未准备好。"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([extensionDirectoryURL])
    }

    func clearError() {
        errorMessage = nil
    }

    private static let installedAppURL = URL(
        fileURLWithPath: "/Applications/toView.app",
        isDirectory: true
    )
    private static let installedHostURL = installedAppURL
        .appendingPathComponent("Contents/Helpers/toViewChromeHost", isDirectory: false)

    private var expectedChromeRootURL: URL {
        userHomeDirectoryURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("Google", isDirectory: true)
            .appendingPathComponent("Chrome", isDirectory: true)
    }

    /// Sandboxed path APIs can report the app container as the home folder.
    /// The account database retains the user's real home, which is the root
    /// used by Chrome and the location explicitly granted through NSOpenPanel.
    private var userHomeDirectoryURL: URL {
        if let account = getpwuid(getuid()),
           let homePath = account.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: homePath), isDirectory: true)
        }
        return fileManager.homeDirectoryForCurrentUser
    }

    private var isValidInstalledHost: Bool {
        let hostURL = Self.installedHostURL
        return Bundle.main.bundleIdentifier == Self.appBundleIdentifier
            && canonicalURL(Bundle.main.bundleURL) == canonicalURL(Self.installedAppURL)
            && isDirectory(at: Self.installedAppURL)
            && !isSymbolicLink(at: Self.installedAppURL)
            && isRegularFile(at: hostURL)
            && !isSymbolicLink(at: hostURL)
            && fileManager.isExecutableFile(atPath: hostURL.path)
    }

    private func detectedChromeApplicationURL() -> URL? {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: Self.chromeBundleIdentifier
        ) else {
            return nil
        }

        let resolvedURL = canonicalURL(applicationURL)
        guard isDirectory(at: resolvedURL),
              Bundle(url: resolvedURL)?.bundleIdentifier == Self.chromeBundleIdentifier
        else {
            return nil
        }
        return resolvedURL
    }

    private func chooseChromeRoot() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "选择 Google Chrome 数据文件夹"
        panel.message = "请选择 ~/Library/Application Support/Google/Chrome。toView 只会写入自己的扩展目录和 Native Messaging 配置。如果看不到该文件夹，请先启动 Chrome 一次。"
        panel.prompt = "选择并准备"
        panel.directoryURL = expectedChromeRootURL
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func validateChromeRoot(_ url: URL) throws {
        guard isDirectory(at: url) else {
            throw IntegrationError.message("所选位置不是文件夹。")
        }

        let selected = canonicalURL(url)
        let expected = canonicalURL(expectedChromeRootURL)
        guard selected == expected else {
            throw IntegrationError.message(
                "请选择这个文件夹：\n\(expectedChromeRootURL.path)"
            )
        }
    }

    private func saveBookmark(for url: URL) throws {
        let data = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(data, forKey: Self.bookmarkKey)
    }

    private func resolveBookmarkedChromeRoot() throws -> (url: URL, isStale: Bool)? {
        guard let bookmarkData = defaults.data(forKey: Self.bookmarkKey) else {
            return nil
        }

        var isStale = false
        let url = try URL(
            resolvingBookmarkData: bookmarkData,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return (url, isStale)
    }

    private func embeddedExtensionResources() throws -> [String: URL] {
        guard let plugInsURL = Bundle.main.builtInPlugInsURL else {
            throw IntegrationError.message("当前 App 中没有找到 Safari 扩展。")
        }
        let candidates = try fileManager.contentsOfDirectory(
            at: plugInsURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        guard let extensionBundle = candidates.lazy
            .filter({ !self.isSymbolicLink(at: $0) })
            .compactMap(Bundle.init(url:))
            .first(where: { $0.bundleIdentifier == Self.safariExtensionBundleIdentifier })
        else {
            throw IntegrationError.message("当前 App 中没有找到 toView Safari 扩展。")
        }

        var resources: [String: URL] = [:]
        for fileName in Self.requiredResourceNames {
            let name = (fileName as NSString).deletingPathExtension
            let fileExtension = (fileName as NSString).pathExtension
            guard let sourceURL = extensionBundle.url(
                forResource: name,
                withExtension: fileExtension
            ), isRegularFile(at: sourceURL), !isSymbolicLink(at: sourceURL) else {
                throw IntegrationError.message("App 内的扩展资源不完整：\(fileName)")
            }
            resources[fileName] = sourceURL
        }

        try validateExtensionManifest(at: resources["manifest.json"]!)
        return resources
    }

    private func installExtension(_ resources: [String: URL], in rootURL: URL) throws {
        let targetURL = rootURL.appendingPathComponent(
            Self.extensionDirectoryName,
            isDirectory: true
        )
        try rejectUnsafeDirectoryTarget(targetURL)
        try validateExtensionDirectoryOwnershipForReplacement(at: targetURL)

        let stagingURL = rootURL.appendingPathComponent(
            ".toView-Unpacked.staging-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: stagingURL,
            withIntermediateDirectories: false
        )
        defer {
            if fileManager.fileExists(atPath: stagingURL.path) {
                try? fileManager.removeItem(at: stagingURL)
            }
        }

        for fileName in Self.requiredResourceNames {
            guard let sourceURL = resources[fileName] else {
                throw IntegrationError.message("缺少扩展资源：\(fileName)")
            }
            try fileManager.copyItem(
                at: sourceURL,
                to: stagingURL.appendingPathComponent(fileName, isDirectory: false)
            )
        }
        try Data(Self.extensionID.utf8).write(
            to: stagingURL.appendingPathComponent(
                Self.ownershipMarkerName,
                isDirectory: false
            ),
            options: [.atomic]
        )
        guard try isPreparedExtension(at: stagingURL) else {
            throw IntegrationError.message("复制后的 Chrome 扩展未通过完整性检查。")
        }

        try safelyReplaceDirectory(at: targetURL, with: stagingURL)
    }

    private func safelyReplaceDirectory(at targetURL: URL, with stagingURL: URL) throws {
        guard fileManager.fileExists(atPath: targetURL.path) else {
            try fileManager.moveItem(at: stagingURL, to: targetURL)
            return
        }

        let backupURL = targetURL.deletingLastPathComponent().appendingPathComponent(
            ".toView-Unpacked.backup-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.moveItem(at: targetURL, to: backupURL)
        do {
            try fileManager.moveItem(at: stagingURL, to: targetURL)
        } catch let installationError {
            if !fileManager.fileExists(atPath: targetURL.path) {
                do {
                    try fileManager.moveItem(at: backupURL, to: targetURL)
                } catch let restorationError {
                    throw IntegrationError.message(
                        "扩展更新失败，原版本也无法自动恢复。备份保留在：\n\(backupURL.path)\n恢复错误：\(restorationError.localizedDescription)"
                    )
                }
            } else {
                throw IntegrationError.message(
                    "扩展更新失败，原版本备份保留在：\n\(backupURL.path)"
                )
            }
            throw installationError
        }
        // The new directory is already active. A cleanup failure should not
        // turn a successful install into an apparent failure or remove it.
        try? fileManager.removeItem(at: backupURL)
    }

    private func installNativeHostManifest(in rootURL: URL) throws {
        let registryURL = rootURL.appendingPathComponent(
            "NativeMessagingHosts",
            isDirectory: true
        )
        try rejectUnsafeDirectoryTarget(registryURL)
        if !fileManager.fileExists(atPath: registryURL.path) {
            try fileManager.createDirectory(at: registryURL, withIntermediateDirectories: false)
        }

        let manifestURL = nativeHostManifestURL(in: rootURL)
        if isSymbolicLink(at: manifestURL) {
            throw IntegrationError.message("拒绝覆盖符号链接形式的 Native Messaging 配置。")
        }
        if fileManager.fileExists(atPath: manifestURL.path), !isRegularFile(at: manifestURL) {
            throw IntegrationError.message("Native Messaging 配置位置不是普通文件。")
        }

        let object: [String: Any] = [
            "name": Self.hostName,
            "description": "toView Chrome Native Messaging Host",
            "path": Self.installedHostURL.path,
            "type": "stdio",
            "allowed_origins": [Self.allowedOrigin]
        ]
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys]
        )
        let temporaryURL = registryURL.appendingPathComponent(
            ".\(Self.hostName).\(UUID().uuidString).json",
            isDirectory: false
        )
        defer {
            if fileManager.fileExists(atPath: temporaryURL.path) {
                try? fileManager.removeItem(at: temporaryURL)
            }
        }
        try data.write(to: temporaryURL, options: [.atomic])
        try fileManager.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: temporaryURL.path
        )

        if fileManager.fileExists(atPath: manifestURL.path) {
            _ = try fileManager.replaceItemAt(
                manifestURL,
                withItemAt: temporaryURL,
                backupItemName: nil,
                options: [.usingNewMetadataOnly]
            )
        } else {
            try fileManager.moveItem(at: temporaryURL, to: manifestURL)
        }
    }

    private func isPreparedExtension(at directoryURL: URL) throws -> Bool {
        if isSymbolicLink(at: directoryURL) {
            throw IntegrationError.message("Chrome 扩展目录不能是符号链接。")
        }
        guard isDirectory(at: directoryURL) else {
            if fileManager.fileExists(atPath: directoryURL.path) {
                throw IntegrationError.message("Chrome 扩展目录位置已被其他文件占用。")
            }
            return false
        }

        for fileName in Self.requiredResourceNames {
            let fileURL = directoryURL.appendingPathComponent(fileName, isDirectory: false)
            guard isRegularFile(at: fileURL), !isSymbolicLink(at: fileURL) else {
                return false
            }
        }
        let markerURL = directoryURL.appendingPathComponent(
            Self.ownershipMarkerName,
            isDirectory: false
        )
        guard isRegularFile(at: markerURL), !isSymbolicLink(at: markerURL),
              String(decoding: try Data(contentsOf: markerURL), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines) == Self.extensionID
        else {
            return false
        }
        try validateExtensionManifest(
            at: directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        )
        return true
    }

    private func installedExtensionMatchesEmbeddedResources(
        at directoryURL: URL,
        resources: [String: URL]
    ) throws -> Bool {
        for fileName in Self.requiredResourceNames {
            guard let sourceURL = resources[fileName] else { return false }
            let installedURL = directoryURL.appendingPathComponent(
                fileName,
                isDirectory: false
            )
            guard try Data(contentsOf: installedURL) == Data(contentsOf: sourceURL) else {
                return false
            }
        }
        return true
    }

    private func validateExtensionDirectoryOwnershipForReplacement(at url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        guard isDirectory(at: url), !isSymbolicLink(at: url) else {
            throw IntegrationError.message("拒绝替换不是 toView 创建的扩展目录。")
        }

        let allowedNames = Set(
            Self.requiredResourceNames + [Self.ownershipMarkerName, ".DS_Store"]
        )
        let existingNames = try Set(
            fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: []
            ).map(\.lastPathComponent)
        )
        guard existingNames.isSubset(of: allowedNames) else {
            throw IntegrationError.message(
                "现有扩展目录包含未知文件。为避免数据丢失，toView 未进行覆盖。"
            )
        }

        let markerURL = url.appendingPathComponent(
            Self.ownershipMarkerName,
            isDirectory: false
        )
        if isRegularFile(at: markerURL), !isSymbolicLink(at: markerURL) {
            let marker = String(decoding: try Data(contentsOf: markerURL), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard marker == Self.extensionID else {
                throw IntegrationError.message("现有扩展目录不属于 toView，未进行覆盖。")
            }
            return
        }

        // Migrate directories created by older toView versions before the
        // ownership marker existed, but only when the fixed manifest ID and
        // complete resource set prove that this is our extension.
        for fileName in Self.requiredResourceNames {
            let fileURL = url.appendingPathComponent(fileName, isDirectory: false)
            guard isRegularFile(at: fileURL), !isSymbolicLink(at: fileURL) else {
                throw IntegrationError.message("现有同名目录不是完整的 toView 扩展，未进行覆盖。")
            }
        }
        do {
            try validateExtensionManifest(
                at: url.appendingPathComponent("manifest.json", isDirectory: false)
            )
        } catch {
            throw IntegrationError.message("现有同名目录不属于 toView，未进行覆盖。")
        }
    }

    private func validateExtensionManifest(at url: URL) throws {
        let data = try Data(contentsOf: url)
        let manifest = try JSONDecoder().decode(ChromeManifest.self, from: data)
        guard manifest.manifestVersion == 3 else {
            throw IntegrationError.message("Chrome 扩展必须使用 Manifest V3。")
        }
        guard manifest.permissions.contains("nativeMessaging") else {
            throw IntegrationError.message("Chrome 扩展缺少 nativeMessaging 权限。")
        }
        guard manifest.key == Self.expectedManifestKey,
              Self.extensionID(forManifestKey: manifest.key) == Self.extensionID else {
            throw IntegrationError.message("Chrome 扩展密钥或固定 ID 不匹配。")
        }
    }

    private func isValidNativeHostManifest(at url: URL) throws -> Bool {
        if isSymbolicLink(at: url) {
            throw IntegrationError.message("Native Messaging 配置不能是符号链接。")
        }
        guard isRegularFile(at: url) else {
            if fileManager.fileExists(atPath: url.path) {
                throw IntegrationError.message("Native Messaging 配置位置不是普通文件。")
            }
            return false
        }

        let data = try Data(contentsOf: url)
        let manifest = try JSONDecoder().decode(NativeHostManifest.self, from: data)
        return manifest.name == Self.hostName
            && manifest.path == Self.installedHostURL.path
            && manifest.type == "stdio"
            && manifest.allowedOrigins == [Self.allowedOrigin]
    }

    private func nativeHostManifestURL(in rootURL: URL) -> URL {
        rootURL
            .appendingPathComponent("NativeMessagingHosts", isDirectory: true)
            .appendingPathComponent("\(Self.hostName).json", isDirectory: false)
    }

    private func rejectUnsafeDirectoryTarget(_ url: URL) throws {
        if isSymbolicLink(at: url) {
            throw IntegrationError.message("拒绝写入符号链接目录：\(url.lastPathComponent)")
        }
        if fileManager.fileExists(atPath: url.path), !isDirectory(at: url) {
            throw IntegrationError.message("目标位置不是文件夹：\(url.lastPathComponent)")
        }
    }

    private func canonicalURL(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
    }

    private func isDirectory(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    private func isRegularFile(at url: URL) -> Bool {
        guard fileManager.fileExists(atPath: url.path), !isDirectory(at: url) else {
            return false
        }
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        return attributes?[.type] as? FileAttributeType == .typeRegular
    }

    private func isSymbolicLink(at url: URL) -> Bool {
        (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription
            ?? error.localizedDescription
        state = .error(message)
        errorMessage = message
    }

    private static func extensionID(forManifestKey key: String) -> String? {
        guard let keyData = Data(base64Encoded: key) else { return nil }
        let digest = SHA256.hash(data: keyData)
        let alphabet = Array("abcdefghijklmnop")
        var result = ""
        result.reserveCapacity(32)
        for byte in digest.prefix(16) {
            result.append(alphabet[Int(byte >> 4)])
            result.append(alphabet[Int(byte & 0x0f)])
        }
        return result
    }
}

private struct ChromeManifest: Decodable {
    let manifestVersion: Int
    let permissions: [String]
    let key: String

    enum CodingKeys: String, CodingKey {
        case manifestVersion = "manifest_version"
        case permissions
        case key
    }
}

private struct NativeHostManifest: Decodable {
    let name: String
    let path: String
    let type: String
    let allowedOrigins: [String]

    enum CodingKeys: String, CodingKey {
        case name
        case path
        case type
        case allowedOrigins = "allowed_origins"
    }
}

private enum IntegrationError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(message): message
        }
    }
}
