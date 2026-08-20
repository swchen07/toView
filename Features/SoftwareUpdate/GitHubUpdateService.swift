import AppKit
import Combine
import Foundation

@MainActor
final class GitHubUpdateService: ObservableObject {
    struct AvailableUpdate: Equatable, Sendable {
        let version: String
        let tagName: String
        let title: String
        let releasePageURL: URL
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate(latestVersion: String)
        case updateAvailable(AvailableUpdate)
        case noPublishedRelease
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    let currentVersion: String
    let currentBuild: String

    private static let repositoryOwner = "swchen07"
    private static let repositoryName = "toView"
    private static let latestReleaseAPIURL = URL(
        string: "https://api.github.com/repos/swchen07/toView/releases/latest"
    )!

    private let session: URLSession
    private var checkGeneration = 0
    private var cachedResult: (date: Date, state: State)?
    private var retryNotBefore: Date?

    init(bundle: Bundle = .main, session: URLSession? = nil) {
        currentVersion = bundle.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "未知"
        currentBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
        self.session = session ?? Self.makeSession()
    }

    var currentVersionDisplay: String {
        "\(currentVersion) (\(currentBuild))"
    }

    var isChecking: Bool {
        state == .checking
    }

    func checkForUpdates() {
        guard !isChecking else { return }

        if let retryNotBefore, retryNotBefore > Date() {
            state = .failed(UpdateCheckError.rateLimited(retryAt: retryNotBefore).localizedDescription)
            return
        }
        retryNotBefore = nil

        if let cachedResult,
           Date().timeIntervalSince(cachedResult.date) < 60 {
            state = cachedResult.state
            return
        }

        checkGeneration += 1
        let generation = checkGeneration
        state = .checking

        Task { [weak self] in
            guard let self else { return }

            do {
                let result = try await fetchLatestRelease()
                guard generation == checkGeneration else { return }
                let evaluatedState = try evaluate(result)
                cachedResult = (Date(), evaluatedState)
                state = evaluatedState
            } catch is CancellationError {
                return
            } catch let error as UpdateCheckError {
                guard generation == checkGeneration else { return }
                if case let .rateLimited(retryAt) = error {
                    retryNotBefore = retryAt ?? Date().addingTimeInterval(60)
                }
                state = .failed(Self.userFacingMessage(for: error))
            } catch {
                guard generation == checkGeneration else { return }
                state = .failed(Self.userFacingMessage(for: error))
            }
        }
    }

    func openAvailableRelease() {
        guard case let .updateAvailable(update) = state else { return }
        if !NSWorkspace.shared.open(update.releasePageURL) {
            state = .failed("无法打开 GitHub Release 下载页。")
        }
    }

    private func fetchLatestRelease() async throws -> GitHubReleaseMetadata? {
        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        let userAgentVersion = ReleaseVersion(currentVersion)?.description ?? "unknown"
        request.setValue(
            "toView-macOS/\(userAgentVersion) (+https://github.com/swchen07/toView)",
            forHTTPHeaderField: "User-Agent"
        )

        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw UpdateCheckError.invalidResponse
        }

        switch response.statusCode {
        case 200:
            return try JSONDecoder().decode(GitHubReleaseMetadata.self, from: data)
        case 404:
            return nil
        case 403, 429:
            throw UpdateCheckError.rateLimited(retryAt: Self.retryDate(from: response))
        default:
            throw UpdateCheckError.httpStatus(response.statusCode)
        }
    }

    private func evaluate(_ release: GitHubReleaseMetadata?) throws -> State {
        guard let release else { return .noPublishedRelease }
        guard !release.draft,
              !release.prerelease,
              release.hasTrustedReleasePage(
                  owner: Self.repositoryOwner,
                  repository: Self.repositoryName
              )
        else {
            throw UpdateCheckError.invalidRelease
        }
        guard let installedVersion = ReleaseVersion(currentVersion),
              let latestVersion = ReleaseVersion(release.tagName)
        else {
            throw UpdateCheckError.invalidVersion
        }

        if installedVersion < latestVersion {
            return .updateAvailable(
                AvailableUpdate(
                    version: latestVersion.description,
                    tagName: release.tagName,
                    title: release.name ?? release.tagName,
                    releasePageURL: release.htmlURL
                )
            )
        }

        return .upToDate(latestVersion: latestVersion.description)
    }

    private static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        configuration.waitsForConnectivity = false
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    private static func retryDate(from response: HTTPURLResponse) -> Date? {
        if let retryAfter = response.value(forHTTPHeaderField: "Retry-After"),
           let seconds = TimeInterval(retryAfter) {
            return Date().addingTimeInterval(seconds)
        }
        if let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset"),
           let epoch = TimeInterval(reset) {
            return Date(timeIntervalSince1970: epoch)
        }
        return nil
    }

    private static func userFacingMessage(for error: Error) -> String {
        if let updateError = error as? UpdateCheckError {
            return updateError.localizedDescription
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet:
                return "当前没有网络连接，无法检查 GitHub Release。"
            case .timedOut:
                return "连接 GitHub 超时，请稍后重试。"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "暂时无法连接 GitHub，请检查网络后重试。"
            default:
                break
            }
        }
        return "检查更新失败：\(error.localizedDescription)"
    }
}

private enum UpdateCheckError: LocalizedError {
    case invalidResponse
    case invalidRelease
    case invalidVersion
    case rateLimited(retryAt: Date?)
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "GitHub 返回了无法识别的响应。"
        case .invalidRelease:
            "GitHub Release 信息不完整或下载地址不可信。"
        case .invalidVersion:
            "无法比较当前版本与 GitHub Release 版本。"
        case let .rateLimited(retryAt):
            if let retryAt {
                "GitHub 暂时限制了检查请求，请在 \(retryAt.formatted(date: .omitted, time: .shortened)) 后重试。"
            } else {
                "GitHub 暂时限制了检查请求，请稍后再试。"
            }
        case let .httpStatus(status):
            "GitHub 检查请求失败（HTTP \(status)）。"
        }
    }
}
