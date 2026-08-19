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
            case .unavailable: "无法检查"
            }
        }

        var systemImage: String {
            switch self {
            case .unknown: "questionmark.circle"
            case .checking: "arrow.triangle.2.circlepath"
            case .enabled: "checkmark.circle.fill"
            case .disabled: "exclamationmark.circle"
            case .unavailable: "xmark.circle"
            }
        }
    }

    static let extensionBundleIdentifier = "com.shawn.toview.Extension"

    @Published private(set) var state: State = .unknown
    @Published private(set) var errorMessage: String?

    func refreshState() {
        state = .checking

        SFSafariExtensionManager.getStateOfSafariExtension(
            withIdentifier: Self.extensionBundleIdentifier
        ) { [weak self] extensionState, error in
            DispatchQueue.main.async {
                guard let self else { return }

                if let error {
                    let message = error.localizedDescription
                    self.state = .unavailable(message)
                    self.errorMessage = "无法读取 Safari 扩展状态：\(message)"
                    return
                }

                guard let extensionState else {
                    self.state = .unavailable("Safari 未返回扩展状态")
                    return
                }

                self.state = extensionState.isEnabled ? .enabled : .disabled
            }
        }
    }

    func openSafariExtensionSettings() {
        SFSafariApplication.showPreferencesForExtension(
            withIdentifier: Self.extensionBundleIdentifier
        ) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }

                if let error {
                    self.errorMessage = "无法打开 Safari 扩展设置：\(error.localizedDescription)"
                } else {
                    // Safari may take a moment to reflect a user change. A later
                    // refresh or view activation obtains the authoritative state.
                    self.refreshState()
                }
            }
        }
    }

    func clearError() {
        errorMessage = nil
    }
}
