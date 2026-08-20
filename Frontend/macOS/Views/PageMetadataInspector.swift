import SwiftUI

struct PageMetadataInspector: View {
    @EnvironmentObject private var store: ReadingListStore

    let page: SavedPage?
    let selectionCount: Int

    @State private var loadedPageID: SavedPage.ID?
    @State private var noteDraft = ""
    @State private var selectedTagIDs: Set<PageTag.ID> = []
    @State private var originalNote = ""
    @State private var originalTagIDs: Set<PageTag.ID> = []
    @State private var newTagName = ""
    @State private var isCreatingTag = false

    private var isDirty: Bool {
        noteDraft != originalNote || selectedTagIDs != originalTagIDs
    }

    private var normalizedNewTagName: String {
        newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            if selectionCount == 1, let page {
                editor(for: page)
            } else {
                selectionPlaceholder
            }
        }
        .frame(minWidth: 270, idealWidth: 320, minHeight: 360)
        .onAppear {
            loadDraft(from: page)
        }
        .onChange(of: page) { updatedPage in
            if updatedPage?.id != loadedPageID || !isDirty {
                loadDraft(from: updatedPage)
            }
        }
        .onChange(of: Set(store.tags.map(\.id))) { validTagIDs in
            selectedTagIDs.formIntersection(validTagIDs)
            originalTagIDs.formIntersection(validTagIDs)
        }
    }

    private func editor(for page: SavedPage) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pageHeader(page)
                    noteEditor
                    tagEditor
                }
                .padding(16)
            }

            Divider()

            HStack {
                if isDirty {
                    Label("有未保存更改", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("还原") {
                    loadDraft(from: page)
                }
                .disabled(!isDirty || store.isPerformingAction)

                Button("保存") {
                    save(pageID: page.id)
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!isDirty || store.isPerformingAction)
            }
            .padding(12)
        }
    }

    private func pageHeader(_ page: SavedPage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("网页信息", systemImage: "info.circle")
                .font(.headline)

            Text(page.title)
                .fontWeight(.medium)
                .lineLimit(2)

            Text(page.url)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var noteEditor: some View {
        GroupBox {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $noteDraft)
                    .font(.body)
                    .frame(minHeight: 130)

                if noteDraft.isEmpty {
                    Text("记录想法、摘要或后续行动…")
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 7)
                        .allowsHitTesting(false)
                }
            }
        } label: {
            Label("笔记", systemImage: "note.text")
        }
    }

    private var tagEditor: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if store.tags.isEmpty {
                    Text("暂无标签，可以在下方新建。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.tags) { tag in
                        Toggle(tag.name, isOn: tagBinding(for: tag.id))
                            .toggleStyle(.checkbox)
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    TextField("新标签名称", text: $newTagName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(createTag)

                    Button(action: createTag) {
                        if isCreatingTag {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "plus")
                        }
                    }
                    .disabled(
                        normalizedNewTagName.isEmpty
                            || isCreatingTag
                            || store.isPerformingAction
                    )
                    .help("新建并勾选标签")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label("标签", systemImage: "tag")
        }
    }

    private var selectionPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: selectionCount == 0 ? "cursorarrow.click" : "rectangle.stack")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)

            Text(selectionCount == 0 ? "选择一个网页" : "已选择 \(selectionCount) 个网页")
                .font(.headline)

            Text(
                selectionCount == 0
                    ? "选择列表中的网页后，可以在这里编辑笔记和标签。"
                    : "笔记和标签仅支持单个网页编辑。"
            )
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tagBinding(for tagID: PageTag.ID) -> Binding<Bool> {
        Binding(
            get: { selectedTagIDs.contains(tagID) },
            set: { isSelected in
                if isSelected {
                    selectedTagIDs.insert(tagID)
                } else {
                    selectedTagIDs.remove(tagID)
                }
            }
        )
    }

    private func loadDraft(from page: SavedPage?) {
        loadedPageID = page?.id
        noteDraft = page?.note ?? ""
        selectedTagIDs = Set(page?.tags.map(\.id) ?? [])
        originalNote = noteDraft
        originalTagIDs = selectedTagIDs
        newTagName = ""
    }

    private func createTag() {
        let name = normalizedNewTagName
        let pageID = loadedPageID
        guard !name.isEmpty, !isCreatingTag, !store.isPerformingAction else { return }

        isCreatingTag = true
        Task {
            let tag = await store.createTag(name: name)
            if loadedPageID == pageID, let tag {
                selectedTagIDs.insert(tag.id)
                newTagName = ""
            }
            isCreatingTag = false
        }
    }

    private func save(pageID: SavedPage.ID) {
        let note = noteDraft
        let tagIDs = selectedTagIDs

        Task {
            guard await store.saveMetadata(pageID: pageID, note: note, tagIDs: tagIDs) else {
                return
            }
            guard loadedPageID == pageID else { return }
            originalNote = note
            originalTagIDs = tagIDs
        }
    }
}
