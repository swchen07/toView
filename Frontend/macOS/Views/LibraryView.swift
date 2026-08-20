import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    private enum LibrarySection: String, CaseIterable, Identifiable {
        case pending
        case archived

        var id: Self { self }

        var title: String {
            switch self {
            case .pending: "待观看"
            case .archived: "已归档"
            }
        }

        var systemImage: String {
            switch self {
            case .pending: "tray.full"
            case .archived: "archivebox"
            }
        }
    }

    @EnvironmentObject private var store: ReadingListStore
    @SceneStorage("library.selectedSection") private var selectedSectionRawValue = LibrarySection.pending.rawValue
    @State private var searchText = ""
    @State private var selectedPageIDs: Set<SavedPage.ID> = []
    @State private var pendingDeleteIDs: Set<SavedPage.ID> = []
    @State private var isConfirmingDelete = false
    @SceneStorage("library.isInspectorPresented") private var isInspectorPresented = true
    @State private var isShowingTagManager = false

    private var selectedSection: LibrarySection {
        get { LibrarySection(rawValue: selectedSectionRawValue) ?? .pending }
        nonmutating set {
            selectedSectionRawValue = newValue.rawValue
            selectedPageIDs.removeAll()
        }
    }

    private var sectionSelection: Binding<LibrarySection?> {
        Binding(
            get: { selectedSection },
            set: { newValue in
                guard let newValue else { return }
                selectedSection = newValue
            }
        )
    }

    private var allPagesInSection: [SavedPage] {
        switch selectedSection {
        case .pending: store.pendingPages
        case .archived: store.archivedPages
        }
    }

    private var visiblePages: [SavedPage] {
        guard !normalizedSearchQuery.isEmpty else { return allPagesInSection }

        return allPagesInSection.filter { page in
            page.title.localizedCaseInsensitiveContains(normalizedSearchQuery)
                || page.url.localizedCaseInsensitiveContains(normalizedSearchQuery)
                || page.note.localizedCaseInsensitiveContains(normalizedSearchQuery)
                || page.tags.contains {
                    $0.name.localizedCaseInsensitiveContains(normalizedSearchQuery)
                }
        }
    }

    private var normalizedSearchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visiblePageIDs: Set<SavedPage.ID> {
        Set(visiblePages.map(\.id))
    }

    private var actionableSelectedPageIDs: Set<SavedPage.ID> {
        selectedPageIDs.intersection(visiblePageIDs)
    }

    private var selectedPages: [SavedPage] {
        visiblePages.filter { actionableSelectedPageIDs.contains($0.id) }
    }

    private var inspectorPage: SavedPage? {
        selectedPages.count == 1 ? selectedPages.first : nil
    }

    var body: some View {
        Group {
            if #available(macOS 14.0, *) {
                libraryNavigation
                    .inspector(isPresented: $isInspectorPresented) {
                        inspectorContent
                            .inspectorColumnWidth(min: 270, ideal: 320, max: 420)
                    }
            } else {
                HSplitView {
                    libraryNavigation
                        .layoutPriority(1)

                    if isInspectorPresented {
                        inspectorContent
                            .frame(minWidth: 270, idealWidth: 320, maxWidth: 420)
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingTagManager) {
            TagManagerView()
                .environmentObject(store)
        }
        .frame(minWidth: 760, minHeight: 480)
        .task {
            await store.reload()
        }
        .onChange(of: visiblePageIDs) { validIDs in
            selectedPageIDs.formIntersection(validIDs)
        }
        .confirmationDialog(
            deleteConfirmationTitle,
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                let ids = pendingDeleteIDs
                pendingDeleteIDs.removeAll()
                Task {
                    await store.delete(ids: ids)
                }
            }
            Button("取消", role: .cancel) {
                pendingDeleteIDs.removeAll()
            }
        } message: {
            Text("此操作无法撤销。")
        }
    }

    private var libraryNavigation: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(selection: sectionSelection) {
                    ForEach(LibrarySection.allCases) { section in
                        Label {
                            HStack {
                                Text(section.title)
                                Spacer()
                                Text("\(count(for: section))")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        } icon: {
                            Image(systemName: section.systemImage)
                        }
                        .tag(section)
                    }
                }
                .listStyle(.sidebar)

                Divider()

                HStack(spacing: 8) {
                    sidebarSettingsEntry
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            VStack(spacing: 0) {
                statusBanners
                pageContent
            }
            .navigationTitle(selectedSection.title)
            .toolbar {
                toolbarContent
            }
        }
    }

    private var inspectorContent: some View {
        PageMetadataInspector(
            page: inspectorPage,
            selectionCount: actionableSelectedPageIDs.count
        )
        .environmentObject(store)
    }

    @ViewBuilder
    private var sidebarSettingsEntry: some View {
        if #available(macOS 14.0, *) {
            SettingsLink {
                sidebarSettingsLabel
            }
            .buttonStyle(.borderless)
            .help("打开设置")
        } else {
            Button(action: openLegacySettingsWindow) {
                sidebarSettingsLabel
            }
            .buttonStyle(.borderless)
            .help("打开设置")
        }
    }

    private var sidebarSettingsLabel: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 15, weight: .medium))
            .frame(width: 28, height: 24)
            .contentShape(Rectangle())
            .accessibilityLabel("设置")
    }

    @ViewBuilder
    private var statusBanners: some View {
        if let startupError = store.startupError {
            LibraryBanner(
                message: startupError,
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange
            )
            Divider()
        }

        if let error = store.errorMessage {
            LibraryBanner(
                message: error,
                systemImage: "xmark.octagon.fill",
                tint: .red,
                dismiss: store.clearError
            )
            Divider()
        }

        if let exportURL = store.lastExportURL {
            LibraryBanner(
                message: "已导出到 \(exportURL.lastPathComponent)",
                systemImage: "checkmark.circle.fill",
                tint: .green,
                primaryActionTitle: "在 Finder 中显示",
                primaryAction: {
                    NSWorkspace.shared.activateFileViewerSelecting([exportURL])
                },
                dismiss: store.clearExportNotice
            )
            Divider()
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        if visiblePages.isEmpty {
            LibraryEmptyView(section: selectedSection.title, isSearching: !normalizedSearchQuery.isEmpty)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $selectedPageIDs) {
                ForEach(visiblePages) { page in
                    LibraryPageRow(page: page, section: selectedSection.rawValue)
                    .tag(page.id)
                }
            }
            .contextMenu(forSelectionType: SavedPage.ID.self) { ids in
                selectionContextMenu(for: ids)
            } primaryAction: { ids in
                openPrimarySelection(ids)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                openSingleSelection()
            } label: {
                Label("打开", systemImage: "arrow.up.forward.app")
            }
            .disabled(selectedPages.count != 1 || store.isPerformingAction)
            .help("打开所选网页")

            Button {
                toggleArchiveForSelection()
            } label: {
                Label(
                    selectedSection == .pending ? "归档" : "恢复",
                    systemImage: selectedSection == .pending ? "archivebox" : "arrow.uturn.backward"
                )
            }
            .disabled(actionableSelectedPageIDs.isEmpty || store.isPerformingAction)

            Button(role: .destructive) {
                requestDelete(actionableSelectedPageIDs)
            } label: {
                Label("删除", systemImage: "trash")
            }
            .disabled(actionableSelectedPageIDs.isEmpty || store.isPerformingAction)

            Menu {
                ForEach(ReadingListStore.ExportKind.allCases) { kind in
                    Button(kind.title) {
                        beginExport(kind)
                    }
                }
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }
            .disabled(store.isPerformingAction)

            Button {
                Task { await store.reload() }
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
            }
            .disabled(store.isLoading)

            Button {
                isShowingTagManager = true
            } label: {
                Label("管理标签", systemImage: "tag")
            }
            .help("统一新建、改名和删除标签")
        }

        if #available(macOS 26.0, *) {
            // A flexible spacer pushes search to the trailing side, while fixed
            // spacing prevents Liquid Glass from merging adjacent toolbar items
            // into the same shared background.
            ToolbarSpacer(.flexible)

            ToolbarItem {
                toolbarSearchField
            }

            ToolbarSpacer(.fixed)

            ToolbarItem {
                inspectorToolbarToggle
            }
        } else {
            // Older macOS releases do not provide ToolbarSpacer. Distinct
            // placements keep search centered and the inspector action trailing.
            ToolbarItem(placement: .principal) {
                toolbarSearchField
            }

            ToolbarItem(placement: .primaryAction) {
                inspectorToolbarToggle
            }
        }
    }

    private var toolbarSearchField: some View {
        NativeToolbarSearchField(
            text: $searchText,
            prompt: "搜索标题、URL、笔记或标签"
        )
        .frame(minWidth: 220, idealWidth: 300, maxWidth: 320)
        .help("搜索标题、URL、笔记或标签")
    }

    private var inspectorToolbarToggle: some View {
        Toggle(isOn: $isInspectorPresented) {
            Label("网页信息", systemImage: "sidebar.trailing")
        }
        .toggleStyle(.button)
        .help(isInspectorPresented ? "隐藏网页信息" : "显示网页信息")
    }

    @ViewBuilder
    private func selectionContextMenu(for ids: Set<SavedPage.ID>) -> some View {
        let actionIDs = ids.intersection(visiblePageIDs)
        let actionSection = selectedSection

        if actionIDs.count == 1, let page = page(for: actionIDs) {
            Button("打开") {
                Task { await store.open(page) }
            }
            .disabled(store.isPerformingAction)

            if actionSection == .pending {
                Button("打开并归档") {
                    Task { await store.open(page, archiveAfterOpening: true) }
                }
                .disabled(store.isPerformingAction)
            }

            Divider()
        }

        Button(actionSection == .pending ? "归档" : "恢复") {
            Task {
                if actionSection == .pending {
                    await store.archive(ids: actionIDs)
                } else {
                    await store.restore(ids: actionIDs)
                }
            }
        }
        .disabled(actionIDs.isEmpty || store.isPerformingAction)

        Button("删除", role: .destructive) {
            selectedPageIDs = actionIDs
            requestDelete(actionIDs)
        }
        .disabled(actionIDs.isEmpty || store.isPerformingAction)
    }

    private var deleteConfirmationTitle: String {
        pendingDeleteIDs.count == 1
            ? "确定删除这个网页吗？"
            : "确定删除这 \(pendingDeleteIDs.count) 个网页吗？"
    }

    private func count(for section: LibrarySection) -> Int {
        switch section {
        case .pending: store.pendingCount
        case .archived: store.archivedPages.count
        }
    }

    private func openSingleSelection() {
        guard !store.isPerformingAction else { return }
        guard let page = selectedPages.first else { return }
        Task { await store.open(page) }
    }

    private func openPrimarySelection(_ ids: Set<SavedPage.ID>) {
        guard !store.isPerformingAction else { return }
        guard ids.count == 1, let page = page(for: ids) else { return }
        Task { await store.open(page) }
    }

    private func page(for ids: Set<SavedPage.ID>) -> SavedPage? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return visiblePages.first { $0.id == id }
    }

    private func toggleArchiveForSelection() {
        let ids = actionableSelectedPageIDs
        let actionSection = selectedSection
        Task {
            if actionSection == .pending {
                await store.archive(ids: ids)
            } else {
                await store.restore(ids: ids)
            }
        }
    }

    private func requestDelete(_ ids: Set<SavedPage.ID>) {
        let validIDs = ids.intersection(visiblePageIDs)
        guard !validIDs.isEmpty else { return }
        pendingDeleteIDs = validIDs
        isConfirmingDelete = true
    }

    private func beginExport(_ kind: ReadingListStore.ExportKind) {
        let panel = NSSavePanel()
        panel.title = "导出 toView 资料库"
        panel.nameFieldStringValue = "toView-资料库.\(kind.filenameExtension)"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        switch kind {
        case .json:
            panel.allowedContentTypes = [.json]
        case .markdown:
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        }

        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }
        Task { await store.export(kind, to: destinationURL) }
    }

    private func openLegacySettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }
}

private struct NativeToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let searchField = NSSearchField()
        searchField.placeholderString = prompt
        searchField.controlSize = .large
        searchField.delegate = context.coordinator
        searchField.sendsSearchStringImmediately = true
        searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        searchField.setAccessibilityLabel("搜索资料库")
        return searchField
    }

    func updateNSView(_ searchField: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if searchField.stringValue != text {
            searchField.stringValue = text
        }
        if searchField.placeholderString != prompt {
            searchField.placeholderString = prompt
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let searchField = notification.object as? NSSearchField else { return }
            text.wrappedValue = searchField.stringValue
        }
    }
}

private struct LibraryPageRow: View {
    let page: SavedPage
    let section: String

    private var displayTitle: String {
        page.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? page.url : page.title
    }

    private var sourceName: String {
        switch page.sourceBrowser {
        case .safari: "Safari"
        case .chrome: "Chrome"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: page.sourceBrowser == .safari ? "safari" : "globe")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(displayTitle)
                        .fontWeight(.medium)
                        .lineLimit(1)

                    if !page.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Image(systemName: "note.text")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("包含笔记")
                    }
                }

                HStack(spacing: 5) {
                    Text(page.url)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    ForEach(Array(page.tags.prefix(2))) { tag in
                        PageTagBadge(name: tag.name)
                    }

                    if page.tags.count > 2 {
                        Text("+\(page.tags.count - 2)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 16)

            Text(sourceName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)

            VStack(alignment: .trailing, spacing: 3) {
                Text("保存 \(page.savedAt.formatted(date: .numeric, time: .shortened))")
                if section == "archived", let archivedAt = page.archivedAt {
                    Text("归档 \(archivedAt.formatted(date: .numeric, time: .shortened))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(width: 150, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

private struct PageTagBadge: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.caption2)
            .lineLimit(1)
            .frame(maxWidth: 90)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.secondary.opacity(0.12), in: Capsule())
    }
}

private struct LibraryEmptyView: View {
    let section: String
    let isSearching: Bool

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: isSearching ? "magnifyingglass" : "tray")
                .font(.system(size: 38))
                .foregroundStyle(.secondary)
            Text(isSearching ? "没有匹配的网页" : "\(section)列表为空")
                .font(.title3.weight(.semibold))
            Text(isSearching ? "尝试搜索其他标题、URL、笔记或标签。" : "在 Safari 或 Chrome 中使用 toView 扩展保存网页。")
                .foregroundStyle(.secondary)
        }
        .padding(32)
    }
}

private struct LibraryBanner: View {
    let message: String
    let systemImage: String
    let tint: Color
    var primaryActionTitle: String?
    var primaryAction: (() -> Void)?
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(message)
                .font(.callout)
                .lineLimit(3)

            Spacer()

            if let primaryActionTitle, let primaryAction {
                Button(primaryActionTitle, action: primaryAction)
            }

            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("关闭")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(tint.opacity(0.08))
    }
}
