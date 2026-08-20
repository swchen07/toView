import AppKit
import SwiftUI

struct MenuBarPanelView: View {
    private enum Section: String, CaseIterable, Identifiable {
        case pending
        case archived

        var id: Self { self }

        var title: String {
            switch self {
            case .pending: "待观看"
            case .archived: "已归档"
            }
        }
    }

    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var store: ReadingListStore
    @ObservedObject var safariExtensionService: SafariExtensionService
    @ObservedObject var chromeIntegrationService: ChromeIntegrationService

    @AppStorage("menuBarItemLimit") private var itemLimit = 8
    @State private var selectedSection: Section = .pending

    private var visiblePages: [SavedPage] {
        let source = selectedSection == .pending ? store.pendingPages : store.archivedPages
        return Array(source.prefix(min(max(itemLimit, 5), 20)))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            pageList
            Divider()
            footer
        }
        .frame(width: 390, height: 500)
        .task {
            await store.reload()
            refreshBrowserIntegrationStates()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("toView")
                        .font(.headline)
                    Text("\(store.pendingCount) 个网页待看")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if store.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        Task { await store.reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("刷新")
                }
            }

            Picker("列表", selection: $selectedSection) {
                ForEach(Section.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)

            if let startupError = store.startupError {
                Label(startupError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(3)
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private var pageList: some View {
        if visiblePages.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: selectedSection == .pending ? "tray" : "archivebox")
                    .font(.system(size: 28))
                    .foregroundStyle(.secondary)
                Text(selectedSection == .pending ? "没有待看网页" : "还没有归档网页")
                    .font(.headline)
                Text(selectedSection == .pending ? "在 Safari 或 Chrome 中点击 toView 即可保存当前页面。" : "归档后的网页会出现在这里。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(visiblePages) { page in
                        MenuBarPageRow(
                            page: page,
                            isArchived: selectedSection == .archived,
                            open: { Task { await store.open(page) } },
                            openAndArchive: { Task { await store.open(page, archiveAfterOpening: true) } },
                            toggleArchive: {
                                Task {
                                    if selectedSection == .pending {
                                        await store.archive(ids: [page.id])
                                    } else {
                                        await store.restore(ids: [page.id])
                                    }
                                }
                            },
                            delete: { Task { await store.delete(ids: [page.id]) } }
                        )
                    }
                }
                .padding(8)
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if let error = store.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                    Button {
                        store.clearError()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider()
            }

            HStack(spacing: 10) {
                Button {
                    openWindow(id: "library")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("打开资料库", systemImage: "rectangle.stack")
                }

                Spacer()

                Menu {
                    pluginMenu

                    settingsEntry

                    Divider()

                    Button("退出 toView") {
                        NSApplication.shared.terminate(nil)
                    }
                    .keyboardShortcut("q")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(12)
        }
    }

    private var pluginMenu: some View {
        Menu {
            Button(action: {}) {
                Label(safariPluginStatusTitle, systemImage: safariPluginStatusImage)
            }
            .disabled(true)

            if chromeIntegrationService.state == .ready {
                Button(action: {}) {
                    // Chrome exposes no API for a native App to confirm whether
                    // an unpacked extension is enabled. Only report what toView
                    // can verify: the files and Native Messaging host are ready.
                    Label("Chrome：已准备，启用需确认", systemImage: "checkmark.circle")
                }
                .disabled(true)
            }

            Divider()

            Button {
                openBrowserIntegrationSettings()
            } label: {
                Label("管理浏览器插件…", systemImage: "slider.horizontal.3")
            }

            Button {
                refreshBrowserIntegrationStates()
            } label: {
                Label("刷新插件状态", systemImage: "arrow.clockwise")
            }
            .disabled(
                safariExtensionService.state == .checking
                    || chromeIntegrationService.state == .checking
                    || chromeIntegrationService.isWorking
            )
        } label: {
            Label("插件", systemImage: "puzzlepiece.extension")
        }
    }

    private var safariPluginStatusTitle: String {
        switch safariExtensionService.state {
        case .unknown:
            "Safari：尚未检查"
        case .checking:
            "Safari：正在检查…"
        case .enabled:
            "Safari：已启用"
        case .disabled:
            "Safari：已安装，未启用"
        case .unavailable:
            "Safari：启用状态需确认"
        }
    }

    private var safariPluginStatusImage: String {
        switch safariExtensionService.state {
        case .enabled:
            "checkmark.circle.fill"
        case .disabled:
            "exclamationmark.circle"
        case .unknown, .checking, .unavailable:
            "safari"
        }
    }

    private func refreshBrowserIntegrationStates() {
        safariExtensionService.refreshState()
        chromeIntegrationService.refresh()
    }

    private func openBrowserIntegrationSettings() {
        UserDefaults.standard.set(
            ToViewSettingsTab.browsers.rawValue,
            forKey: ToViewSettingsTab.selectionKey
        )
        openLegacySettingsWindow()
    }

    @ViewBuilder
    private var settingsEntry: some View {
        if #available(macOS 14.0, *) {
            SettingsLink {
                Label("设置…", systemImage: "gearshape")
            }
        } else {
            Button {
                openLegacySettingsWindow()
            } label: {
                Label("设置…", systemImage: "gearshape")
            }
        }
    }

    private func openLegacySettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }
}

private struct MenuBarPageRow: View {
    let page: SavedPage
    let isArchived: Bool
    let open: () -> Void
    let openAndArchive: () -> Void
    let toggleArchive: () -> Void
    let delete: () -> Void

    private var title: String {
        page.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? page.url : page.title
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: page.sourceBrowser == .safari ? "safari" : "globe")
                        .frame(width: 22, height: 22)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .fontWeight(.medium)
                            .lineLimit(1)
                        Text(page.url)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: toggleArchive) {
                Image(systemName: isArchived ? "arrow.uturn.backward" : "archivebox")
            }
            .buttonStyle(.borderless)
            .help(isArchived ? "恢复到待观看" : "归档")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.001))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .contextMenu {
            Button("打开", action: open)
            if !isArchived {
                Button("打开并归档", action: openAndArchive)
            }
            Divider()
            Button(isArchived ? "恢复" : "归档", action: toggleArchive)
            Button("删除", role: .destructive, action: delete)
        }
    }
}
