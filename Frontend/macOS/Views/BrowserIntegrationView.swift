import AppKit
import SwiftUI

struct BrowserIntegrationView: View {
    @ObservedObject var safariExtensionService: SafariExtensionService
    @ObservedObject var chromeIntegrationService: ChromeIntegrationService

    @State private var isChromeGuidePresented = false
    @State private var chromePathWasCopied = false

    var body: some View {
        Form {
            Section("可用浏览器") {
                safariRow
                chromeRow
            }

            Section {
                Label {
                    Text("Safari 扩展随 toView App 安装；Chrome 出于安全原因，需要你在扩展管理页完成最后一次确认。")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lock.shield")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isChromeGuidePresented) {
            ChromeInstallationGuideView(
                chromeIntegrationService: chromeIntegrationService,
                pathWasCopied: chromePathWasCopied
            )
        }
        .alert(integrationErrorTitle, isPresented: integrationErrorPresented) {
            Button("好") {
                clearIntegrationErrors()
            }
        } message: {
            Text(integrationErrorMessage ?? "未知错误")
        }
    }

    private var safariRow: some View {
        BrowserSetupRow(
            browserName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            statusTitle: safariExtensionService.state.title,
            statusSystemImage: safariExtensionService.state.systemImage,
            statusColor: safariStateColor,
            detail: safariExtensionService.state.detail
                ?? "扩展已包含在 toView App 中，只需在 Safari 设置中确认启用。"
        ) {
            Button {
                safariExtensionService.openSafariExtensionSettings()
            } label: {
                Label("打开 Safari 设置", systemImage: "arrow.up.forward.app")
            }

            Button {
                safariExtensionService.refreshState()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .labelStyle(.iconOnly)
            .help("刷新 Safari 扩展状态")
            .disabled(safariExtensionService.state == .checking)
        }
    }

    private var chromeRow: some View {
        BrowserSetupRow(
            browserName: "Google Chrome",
            bundleIdentifier: "com.google.Chrome",
            statusTitle: chromeStatus.title,
            statusSystemImage: chromeStatus.systemImage,
            statusColor: chromeStatus.color,
            detail: chromeStatus.detail
        ) {
            Button {
                performChromePrimaryAction()
            } label: {
                Label(chromeStatus.actionTitle, systemImage: chromeStatus.actionSystemImage)
            }
            .disabled(chromeStatus.actionIsDisabled || chromeIntegrationService.isWorking)

            Button {
                chromeIntegrationService.refresh()
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .labelStyle(.iconOnly)
            .help("刷新 Chrome 集成状态")
            .disabled(chromeIntegrationService.isWorking)
        }
    }

    private var safariStateColor: Color {
        switch safariExtensionService.state {
        case .enabled:
            .green
        case .disabled:
            .orange
        case .unknown, .checking, .unavailable:
            .secondary
        }
    }

    private var chromeStatus: ChromeStatusPresentation {
        switch chromeIntegrationService.state {
        case .checking:
            ChromeStatusPresentation(
                title: "正在检查…",
                systemImage: "arrow.triangle.2.circlepath",
                color: .secondary,
                detail: "正在检查 Chrome、扩展文件和本机通信配置。",
                actionTitle: "正在检查",
                actionSystemImage: "hourglass",
                actionIsDisabled: true
            )
        case .chromeNotInstalled:
            ChromeStatusPresentation(
                title: "未安装",
                systemImage: "xmark.circle",
                color: .secondary,
                detail: "未检测到 Google Chrome。安装 Chrome 后即可继续配置。",
                actionTitle: "未安装 Chrome",
                actionSystemImage: "globe",
                actionIsDisabled: true
            )
        case .needsAppInstall:
            ChromeStatusPresentation(
                title: "需先安装 App",
                systemImage: "exclamationmark.circle",
                color: .orange,
                detail: "请先将 toView.app 放入“应用程序”文件夹并从那里运行，再配置 Chrome。",
                actionTitle: "先安装 toView",
                actionSystemImage: "app.badge",
                actionIsDisabled: true
            )
        case .needsSetup:
            ChromeStatusPresentation(
                title: "可以准备或更新",
                systemImage: "arrow.down.circle",
                color: .orange,
                detail: "请先至少启动 Chrome 一次。toView 会准备或更新扩展文件与本机通信配置。",
                actionTitle: "准备或更新",
                actionSystemImage: "shippingbox",
                actionIsDisabled: false
            )
        case .ready:
            ChromeStatusPresentation(
                title: "安装文件已准备",
                systemImage: "checkmark.circle.fill",
                color: .green,
                detail: "本机配置已经完成；Chrome 仍需要你在扩展管理页确认加载。",
                actionTitle: "继续安装",
                actionSystemImage: "arrow.up.forward.app",
                actionIsDisabled: false
            )
        case let .error(message):
            ChromeStatusPresentation(
                title: "检查失败",
                systemImage: "exclamationmark.triangle",
                color: .red,
                detail: message,
                actionTitle: "重新准备",
                actionSystemImage: "shippingbox",
                actionIsDisabled: false
            )
        }
    }

    private func performChromePrimaryAction() {
        switch chromeIntegrationService.state {
        case .needsSetup:
            if chromeIntegrationService.prepareChrome() {
                presentChromeGuide()
            }
        case .ready:
            presentChromeGuide()
        case .error:
            if chromeIntegrationService.prepareChrome() {
                presentChromeGuide()
            }
        case .checking, .chromeNotInstalled, .needsAppInstall:
            break
        }
    }

    private func presentChromeGuide() {
        chromePathWasCopied = copyChromeExtensionPath()
        isChromeGuidePresented = true
    }

    private func copyChromeExtensionPath() -> Bool {
        guard let extensionDirectoryURL = chromeIntegrationService.extensionDirectoryURL else {
            return false
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(
            extensionDirectoryURL.path(percentEncoded: false),
            forType: .string
        )
    }

    private var integrationErrorMessage: String? {
        safariExtensionService.errorMessage ?? chromeIntegrationService.errorMessage
    }

    private var integrationErrorTitle: String {
        safariExtensionService.errorMessage == nil ? "Chrome 集成" : "Safari 扩展"
    }

    private var integrationErrorPresented: Binding<Bool> {
        Binding(
            get: { integrationErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    clearIntegrationErrors()
                }
            }
        )
    }

    private func clearIntegrationErrors() {
        safariExtensionService.clearError()
        chromeIntegrationService.clearError()
    }
}

private struct BrowserSetupRow<Actions: View>: View {
    let browserName: String
    let bundleIdentifier: String
    let statusTitle: String
    let statusSystemImage: String
    let statusColor: Color
    let detail: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            BrowserApplicationIcon(bundleIdentifier: bundleIdentifier)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(browserName)
                        .font(.headline)

                    Spacer(minLength: 8)

                    Label(statusTitle, systemImage: statusSystemImage)
                        .font(.caption)
                        .foregroundStyle(statusColor)
                }

                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    actions()
                }
                .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct BrowserApplicationIcon: View {
    let bundleIdentifier: String

    var body: some View {
        Group {
            if let icon = applicationIcon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "globe")
                    .resizable()
                    .scaledToFit()
                    .padding(6)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }

    private var applicationIcon: NSImage? {
        guard let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleIdentifier
        ) else {
            return nil
        }

        return NSWorkspace.shared.icon(forFile: applicationURL.path)
    }
}

private struct ChromeStatusPresentation {
    let title: String
    let systemImage: String
    let color: Color
    let detail: String
    let actionTitle: String
    let actionSystemImage: String
    let actionIsDisabled: Bool
}

private struct ChromeInstallationGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var chromeIntegrationService: ChromeIntegrationService
    let pathWasCopied: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                BrowserApplicationIcon(bundleIdentifier: "com.google.Chrome")

                VStack(alignment: .leading, spacing: 2) {
                    Text("在 Chrome 中完成安装")
                        .font(.title2.weight(.semibold))
                    Text("本机准备工作已完成，还需要在 Chrome 中确认一次。")
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            VStack(alignment: .leading, spacing: 8) {
                preparationRow("扩展文件已准备")
                preparationRow("Native Messaging Host 已配置")
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("在 Chrome 中完成以下步骤")
                    .font(.headline)

                instructionRow(
                    number: 1,
                    text: "点击下方“打开 Chrome”，在地址栏输入 chrome://extensions 并回车，然后开启右上角的“开发者模式”。"
                )
                instructionRow(number: 2, text: "点击“加载已解压的扩展程序”（Load unpacked）。")
                instructionRow(number: 3, text: "在文件选择器中按 ⇧⌘G，粘贴扩展目录路径，然后选择该文件夹。")
            }

            if let extensionDirectoryURL = chromeIntegrationService.extensionDirectoryURL {
                VStack(alignment: .leading, spacing: 5) {
                    Label(
                        pathWasCopied ? "扩展目录路径已复制" : "扩展目录",
                        systemImage: pathWasCopied ? "doc.on.clipboard.fill" : "folder"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(pathWasCopied ? .green : .secondary)

                    Text(extensionDirectoryURL.path(percentEncoded: false))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(extensionDirectoryURL.path(percentEncoded: false))
                }
            }

            Text("Chrome 不允许普通 App 直接打开内部管理页或静默启用未上架的扩展，因此最后的加载确认必须由你完成。扩展目录路径已保留在剪贴板中。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button {
                    chromeIntegrationService.revealExtensionDirectory()
                } label: {
                    Label("在 Finder 中显示", systemImage: "folder")
                }
                .disabled(chromeIntegrationService.extensionDirectoryURL == nil)

                Spacer()

                Button("完成") {
                    dismiss()
                }

                Button {
                    chromeIntegrationService.openChromeForExtensionsSetup()
                } label: {
                    Label("打开 Chrome", systemImage: "arrow.up.forward.app")
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540)
    }

    private func preparationRow(_ title: String) -> some View {
        Label(title, systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
    }

    private func instructionRow(number: Int, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text("\(number)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(.tint, in: Circle())

            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
