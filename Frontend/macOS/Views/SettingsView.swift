import AppKit
import SwiftUI

enum ToViewSettingsTab: String {
    static let selectionKey = "toViewSettingsSelectedTab"

    case general
    case browsers
}

struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ToViewSettingsTab.selectionKey) private var selectedTab = ToViewSettingsTab.general.rawValue
    @ObservedObject var safariExtensionService: SafariExtensionService
    @ObservedObject var chromeIntegrationService: ChromeIntegrationService
    @ObservedObject var updateService: GitHubUpdateService

    var body: some View {
        TabView(selection: $selectedTab) {
            GeneralSettingsView(updateService: updateService)
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }
                .tag(ToViewSettingsTab.general.rawValue)

            BrowserIntegrationView(
                safariExtensionService: safariExtensionService,
                chromeIntegrationService: chromeIntegrationService
            )
            .tabItem {
                Label("浏览器", systemImage: "puzzlepiece.extension")
            }
            .tag(ToViewSettingsTab.browsers.rawValue)
        }
        .frame(width: 580, height: 520)
        .task {
            refreshBrowserStates()
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                refreshBrowserStates()
            }
        }
    }

    private func refreshBrowserStates() {
        safariExtensionService.refreshState()
        chromeIntegrationService.refresh()
    }
}

private struct GeneralSettingsView: View {
    @EnvironmentObject private var store: ReadingListStore
    @AppStorage("menuBarItemLimit") private var menuBarItemLimit = 8
    @ObservedObject var updateService: GitHubUpdateService

    var body: some View {
        Form {
            Section("菜单栏") {
                LabeledContent("每个列表显示") {
                    Stepper(value: $menuBarItemLimit, in: 5...20) {
                        Text("\(menuBarItemLimit) 项")
                            .monospacedDigit()
                            .frame(minWidth: 42, alignment: .trailing)
                    }
                    .fixedSize()
                }
            }

            Section("本地数据") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("数据库位置")

                    Text(databaseDisplayPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(databaseFullPath)
                }

                Button {
                    revealDatabase()
                } label: {
                    Label("在 Finder 中显示", systemImage: "folder")
                }
                .disabled(store.databaseURL == nil)

                if let startupError = store.startupError {
                    Label(startupError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            SoftwareUpdateSettingsSection(updateService: updateService)

            Section("关于") {
                Text("toView 将网页元数据保存在本机，不需要账号或云端服务。浏览器扩展只在你主动点击时读取当前页面。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .task {
            menuBarItemLimit = min(max(menuBarItemLimit, 5), 20)
        }
    }

    private var databaseFullPath: String {
        store.databaseURL?.path(percentEncoded: false) ?? "不可用"
    }

    private var databaseDisplayPath: String {
        guard store.databaseURL != nil else { return databaseFullPath }
        return (databaseFullPath as NSString).abbreviatingWithTildeInPath
    }

    private func revealDatabase() {
        guard let databaseURL = store.databaseURL else { return }

        if FileManager.default.fileExists(atPath: databaseURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([databaseURL])
        } else {
            NSWorkspace.shared.open(databaseURL.deletingLastPathComponent())
        }
    }
}
