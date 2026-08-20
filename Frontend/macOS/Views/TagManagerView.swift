import SwiftUI

struct TagManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ReadingListStore

    @State private var selectedTagID: PageTag.ID?
    @State private var newTagName = ""
    @State private var renameDraft = ""
    @State private var pendingDeleteTag: PageTag?

    private var selectedTag: PageTag? {
        guard let selectedTagID else { return nil }
        return store.tags.first { $0.id == selectedTagID }
    }

    private var normalizedNewTagName: String {
        newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedRenameDraft: String {
        renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            if let error = store.errorMessage {
                errorBanner(error)
                Divider()
            }

            createTagBar
                .padding(12)

            Divider()

            tagList

            Divider()

            selectedTagEditor
                .padding(12)

            Divider()

            HStack {
                Text("删除标签只会移除网页关联，不会删除网页。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("完成") {
                    dismiss()
                }
            }
            .padding(12)
        }
        .frame(width: 520, height: 480)
        .task {
            await store.reload()
        }
        .onChange(of: selectedTagID) { _ in
            renameDraft = selectedTag?.name ?? ""
        }
        .onChange(of: Set(store.tags.map(\.id))) { validTagIDs in
            if let selectedTagID, !validTagIDs.contains(selectedTagID) {
                self.selectedTagID = nil
                renameDraft = ""
            }
        }
        .confirmationDialog(
            "删除标签“\(pendingDeleteTag?.name ?? "")”？",
            isPresented: Binding(
                get: { pendingDeleteTag != nil },
                set: { isPresented in
                    if !isPresented { pendingDeleteTag = nil }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("删除标签", role: .destructive) {
                guard let tag = pendingDeleteTag else { return }
                pendingDeleteTag = nil
                Task {
                    if await store.deleteTag(id: tag.id), selectedTagID == tag.id {
                        selectedTagID = nil
                        renameDraft = ""
                    }
                }
            }
            Button("取消", role: .cancel) {
                pendingDeleteTag = nil
            }
        } message: {
            let usageCount = pendingDeleteTag.map { store.usageCount(for: $0.id) } ?? 0
            Text("该标签用于 \(usageCount) 个网页。删除后只会解除这些关联。")
        }
    }

    private var header: some View {
        HStack {
            Label("标签管理", systemImage: "tag")
                .font(.headline)
            Spacer()
            if store.isLoading || store.isPerformingAction {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(14)
    }

    private var createTagBar: some View {
        HStack(spacing: 8) {
            TextField("新标签名称", text: $newTagName)
                .textFieldStyle(.roundedBorder)
                .onSubmit(createTag)

            Button("新建") {
                createTag()
            }
            .disabled(normalizedNewTagName.isEmpty || store.isPerformingAction)
        }
    }

    @ViewBuilder
    private var tagList: some View {
        if store.tags.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "tag.slash")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("还没有标签")
                    .font(.headline)
                Text("在上方输入名称来创建第一个标签。")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $selectedTagID) {
                ForEach(store.tags) { tag in
                    HStack {
                        Text(tag.name)
                            .lineLimit(1)
                        Spacer()
                        Text("\(store.usageCount(for: tag.id)) 个网页")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .tag(tag.id)
                }
            }
        }
    }

    @ViewBuilder
    private var selectedTagEditor: some View {
        if let selectedTag {
            HStack(spacing: 8) {
                TextField("标签名称", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(renameSelectedTag)

                Button("改名") {
                    renameSelectedTag()
                }
                .disabled(
                    normalizedRenameDraft.isEmpty
                        || normalizedRenameDraft == selectedTag.name
                        || store.isPerformingAction
                )

                Button("删除", role: .destructive) {
                    pendingDeleteTag = selectedTag
                }
                .disabled(store.isPerformingAction)
            }
        } else {
            Text("选择一个标签后可改名或删除。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
            Spacer()
            Button {
                store.clearError()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func createTag() {
        let name = normalizedNewTagName
        guard !name.isEmpty, !store.isPerformingAction else { return }

        Task {
            guard let tag = await store.createTag(name: name) else { return }
            newTagName = ""
            selectedTagID = tag.id
            renameDraft = tag.name
        }
    }

    private func renameSelectedTag() {
        guard let selectedTag else { return }
        let name = normalizedRenameDraft
        guard !name.isEmpty, name != selectedTag.name, !store.isPerformingAction else { return }

        Task {
            guard let renamedTag = await store.renameTag(id: selectedTag.id, name: name) else {
                return
            }
            renameDraft = renamedTag.name
        }
    }
}
