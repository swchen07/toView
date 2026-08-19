import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ReadingListStore
    @ObservedObject var safariExtensionService: SafariExtensionService

    @AppStorage("menuBarItemLimit") private var menuBarItemLimit = 8

    var body: some View {
        Form {
            Section("Safari 扩展") {
                LabeledContent("状态") {
                    Label(
                        safariExtensionService.state.title,
                        systemImage: safariExtensionService.state.systemImage
                    )
                    .foregroundStyle(extensionStateColor)
                }

                HStack {
                    Button("在 Safari 中打开扩展设置…") {
                        safariExtensionService.openSafariExtensionSettings()
                    }

                    Button("刷新状态") {
                        safariExtensionService.refreshState()
                    }
                    .disabled(safariExtensionService.state == .checking)
                }
            }

            Section("菜单栏") {
                Stepper(value: $menuBarItemLimit, in: 5...20) {
                    LabeledContent("每个列表显示") {
                        Text("\(menuBarItemLimit) 项")
                            .monospacedDigit()
                    }
                }
            }

            Section("本地数据") {
                LabeledContent("数据库") {
                    Text(store.databaseURL?.path(percentEncoded: false) ?? "不可用")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Button("在 Finder 中显示") {
                    revealDatabase()
                }
                .disabled(store.databaseURL == nil)

                if let startupError = store.startupError {
                    Label(startupError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("关于") {
                Text("toView 将网页元数据保存在本机，不需要账号或云端服务。Safari 扩展只在你主动点击时读取当前页面。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 440)
        .task {
            safariExtensionService.refreshState()
        }
        .alert(
            "Safari 扩展",
            isPresented: Binding(
                get: { safariExtensionService.errorMessage != nil },
                set: { isPresented in
                    if !isPresented { safariExtensionService.clearError() }
                }
            )
        ) {
            Button("好") {
                safariExtensionService.clearError()
            }
        } message: {
            Text(safariExtensionService.errorMessage ?? "未知错误")
        }
    }

    private var extensionStateColor: Color {
        switch safariExtensionService.state {
        case .enabled: .green
        case .disabled, .unavailable: .orange
        case .unknown, .checking: .secondary
        }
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
