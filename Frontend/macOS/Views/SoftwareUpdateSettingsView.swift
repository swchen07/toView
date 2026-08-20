import SwiftUI

struct SoftwareUpdateSettingsSection: View {
    @ObservedObject var updateService: GitHubUpdateService

    var body: some View {
        Section("软件更新") {
            LabeledContent("当前版本") {
                Text(updateService.currentVersionDisplay)
                    .monospacedDigit()
            }

            updateStatus

            HStack(spacing: 8) {
                Button {
                    updateService.checkForUpdates()
                } label: {
                    Label(
                        updateService.isChecking ? "正在检查…" : "检查更新",
                        systemImage: "arrow.triangle.2.circlepath"
                    )
                }
                .disabled(updateService.isChecking)

                if case .updateAvailable = updateService.state {
                    Button {
                        updateService.openAvailableRelease()
                    } label: {
                        Label("前往 GitHub 下载", systemImage: "arrow.up.forward.app")
                    }
                }
            }

            Text("发现新版后会打开项目的 GitHub Release 页面。当前未签名预览版不会静默覆盖 App；下载后退出 toView，并替换“应用程序”中的旧版本即可，本地资料库不会丢失。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var updateStatus: some View {
        switch updateService.state {
        case .idle:
            Label("从 GitHub Releases 检查公开版本", systemImage: "shippingbox")
                .foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在连接 GitHub…")
                    .foregroundStyle(.secondary)
            }
        case let .upToDate(latestVersion):
            Label(
                "当前版本不低于 GitHub 最新版（\(latestVersion)）",
                systemImage: "checkmark.circle.fill"
            )
            .foregroundStyle(.green)
        case let .updateAvailable(update):
            VStack(alignment: .leading, spacing: 3) {
                Label("发现新版本 \(update.version)", systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.orange)
                Text(update.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .noPublishedRelease:
            Label("GitHub 上尚未找到公开 Release", systemImage: "info.circle")
                .foregroundStyle(.orange)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
