import Combine
import Foundation
import SafariServices

@MainActor
final class SafariExtensionService: ObservableObject {
    enum State: Equatable {
        case unknown
        case checking
        case enabled
        case disabled
        case unavailable(String)

        var title: String {
            switch self {
            case .unknown: "尚未检查"
            case .checking: "正在检查…"
            case .enabled: "已启用"
            case .disabled: "未启用"
            case .unavailable: "需在 Safari 中确认"
            }
        }

        var detail: String? {
            switch self {
            case .unknown, .checking, .enabled:
                nil
            case .disabled:
                "请在 Safari → 设置 → 扩展中启用 toView Extension。"
            case let .unavailable(message):
                message
            }
        }

        var systemImage: String {
            switch self {
            case .unknown: "questionmark.circle"
            case .checking: "arrow.triangle.2.circlepath"
            case .enabled: "checkmark.circle.fill"
            case .disabled: "exclamationmark.circle"
            case .unavailable: "info.circle"
            }
        }
    }

    static let extensionBundleIdentifier = "com.shawn.toview.Extension"

    @Published private(set) var state: State = .unknown
    @Published private(set) var errorMessage: String?
    private var refreshGeneration = 0

    func refreshState() {
        refreshGeneration &+= 1
        let generation = refreshGeneration

        state = .checking
        errorMessage = nil

        SFSafariExtensionManager.getStateOfSafariExtension(
            withIdentifier: Self.extensionBundleIdentifier
        ) { [weak self] extensionState, error in
            DispatchQueue.main.async {
                guard let self, self.refreshGeneration == generation else {
                    return
                }

                if let error {
                    self.state = .unavailable(Self.statusGuidance(for: error))
                    return
                }

                guard let extensionState else {
                    self.state = .unavailable(
                        "Safari 没有返回扩展状态。请在 Safari → 设置 → 扩展中确认。"
                    )
                    return
                }

                self.state = extensionState.isEnabled ? .enabled : .disabled
                self.errorMessage = nil
            }
        }
    }

    func openSafariExtensionSettings() {
        errorMessage = nil

        SFSafariApplication.showPreferencesForExtension(
            withIdentifier: Self.extensionBundleIdentifier
        ) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }

                if let error {
                    self.errorMessage = "无法打开 Safari 扩展设置：\(error.localizedDescription)"
                }
            }
        }
    }

    func clearError() {
        errorMessage = nil
    }

    private static func statusGuidance(for error: Error) -> String {
        let cocoaError = error as NSError

        // SafariServices reports SFErrorNoExtensionFound (code 1) for some
        // ad-hoc/unsigned builds even when PlugInKit has registered the web
        // extension correctly. In that situation the enabled state is simply
        // not observable from the containing app; it does not mean the user
        // needs to reinstall the extension.
        if cocoaError.domain == SFErrorDomain, cocoaError.code == 1 {
            if containsEmbeddedSafariExtension {
                return "扩展已随 App 安装，但 Safari 无法向此版本返回启用状态。请以 Safari → 设置 → 扩展中的开关为准。"
            }

            return "当前 App 中没有找到 Safari 扩展。请重新下载并保留完整的 toView.app。"
        }

        return "Safari 状态服务暂时不可用（\(cocoaError.domain) \(cocoaError.code)）。请在 Safari → 设置 → 扩展中确认。"
    }

    private static var containsEmbeddedSafariExtension: Bool {
        guard let plugInsURL = Bundle.main.builtInPlugInsURL,
              let plugInURLs = try? FileManager.default.contentsOfDirectory(
                  at: plugInsURL,
                  includingPropertiesForKeys: nil,
                  options: [.skipsHiddenFiles]
              )
        else {
            return false
        }

        return plugInURLs.contains { url in
            Bundle(url: url)?.bundleIdentifier == extensionBundleIdentifier
        }
    }
}
