import SwiftUI

struct FileActionPresentation: Equatable {
    let renameTitle: String
    let canMoveManagedFile: Bool

    init(item: ShelfItem, managedRelativePath: String?) {
        canMoveManagedFile = managedRelativePath != nil
            && item.sourceKind != .imageDirectory
            && item.status == .available
        renameTitle = canMoveManagedFile ? L10n.text("重命名文件") : L10n.text("修改显示名称")
    }
}

struct FileActions: ViewModifier {
    let item: ShelfItem
    let folders: [ShelfFolder]
    let managedRelativePath: String?
    let onRelocate: () -> Void
    let onEdit: () -> Void
    let onRename: () -> Void
    let onMoveManagedFile: () -> Void
    let onNewCategory: () -> Void
    let onMove: (UUID?) -> Void
    let onRemove: () -> Void

    func body(content: Content) -> some View {
        let presentation = FileActionPresentation(
            item: item,
            managedRelativePath: managedRelativePath
        )
        content.contextMenu {
            if item.status == .unavailable {
                Button(
                    item.sourceKind == .imageDirectory ? L10n.text("重新选择文件夹") : L10n.text("重新定位原文件"),
                    systemImage: "arrow.triangle.2.circlepath",
                    action: onRelocate
                )
            }
            Button("编辑书籍", systemImage: "pencil", action: onEdit)
            if presentation.canMoveManagedFile {
                Button(presentation.renameTitle, systemImage: "doc", action: onRename)
                Button(
                    L10n.text("移动到本地文件夹"),
                    systemImage: "folder.badge.gearshape",
                    action: onMoveManagedFile
                )
            }
            CategoryActions(item: item, folders: folders, create: onNewCategory, move: onMove)
            Button(
                L10n.text("从书架移除"),
                systemImage: "trash",
                role: .destructive,
                action: onRemove
            )
        }
    }
}

struct RenameSheet: View {
    let item: ShelfItem
    let changesSourceFile: Bool
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(
        item: ShelfItem,
        changesSourceFile: Bool = false,
        onSave: @escaping (String) -> Void
    ) {
        self.item = item
        self.changesSourceFile = changesSourceFile
        self.onSave = onSave
        _name = State(
            initialValue: changesSourceFile ? item.originalFileName : item.displayName
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(changesSourceFile ? L10n.text("文件名") : L10n.text("显示名称"), text: $name)
                LabeledContent("原始文件名", value: item.originalFileName)
                if changesSourceFile {
                    Text("保存后会同时修改“文件”App 中的实际文件名；未填写扩展名时会自动保留原扩展名。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(changesSourceFile ? L10n.text("重命名文件") : L10n.text("修改名称"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct ManagedFileMoveSheet: View {
    let item: ShelfItem
    let currentRelativePath: String
    let folderPaths: [String]
    let onSave: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var destination: String

    init(
        item: ShelfItem,
        currentRelativePath: String,
        folderPaths: [String],
        onSave: @escaping (String?) -> Void
    ) {
        self.item = item
        self.currentRelativePath = currentRelativePath
        self.folderPaths = folderPaths
        self.onSave = onSave
        let parent = (currentRelativePath as NSString).deletingLastPathComponent
        _destination = State(initialValue: parent == "." ? "" : parent)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("目标位置") {
                    TextField("相对文件夹路径", text: $destination)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("本地阅读根目录") {
                        destination = ""
                    }
                }
                if !folderPaths.isEmpty {
                    Section("已有文件夹") {
                        ForEach(folderPaths, id: \.self) { path in
                            Button(path) {
                                destination = path
                            }
                        }
                    }
                }
                Section {
                    Text("保存后会移动“文件”App 中的实际文件。目标位置存在同名文件时不会覆盖。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(L10n.text("移动到本地文件夹"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("移动") {
                        let trimmed = destination
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(trimmed.isEmpty ? nil : trimmed)
                        dismiss()
                    }
                }
            }
        }
    }
}

struct CategoryActions: View {
    let item: ShelfItem
    let folders: [ShelfFolder]
    let create: () -> Void
    let move: (UUID?) -> Void

    var body: some View {
        Menu("归入分类", systemImage: "tag") {
            Button("新建分类", systemImage: "plus", action: create)
                .accessibilityIdentifier("category-new-for-book")
            if !folders.isEmpty {
                Divider()
                ForEach(folders) { folder in
                    Button(folder.name, systemImage: item.folderID == folder.id ? "checkmark" : "tag") {
                        move(folder.id)
                    }.disabled(item.folderID == folder.id)
                }
            }
        }
        if item.folderID != nil {
            Button("移出分类", systemImage: "tag.slash") { move(nil) }
        }
    }
}

struct CategoryDraft: Identifiable {
    let id = UUID()
    var folder: ShelfFolder?
    var preselected: Set<UUID> = []
}

struct CategoryEditor: View {
    let draft: CategoryDraft
    let store: LibraryStore
    let onSaved: (ShelfFolder) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var selection: Set<UUID>
    @State private var query = ""
    @State private var saving = false
    @State private var error: String?
    private let initial: Set<UUID>

    init(draft: CategoryDraft, store: LibraryStore, onSaved: @escaping (ShelfFolder) -> Void) {
        self.draft = draft
        self.store = store
        self.onSaved = onSaved
        _name = State(initialValue: draft.folder?.name ?? "")
        let members = draft.folder.map { folder in
            Set(store.items.filter { $0.folderID == folder.id }.map(\.id))
        } ?? []
        initial = members
        _selection = State(initialValue: members.union(draft.preselected))
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        store.folders.contains {
            $0.id != draft.folder?.id && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }
    }

    var body: some View {
        let names = Dictionary(uniqueKeysWithValues: store.folders.map { ($0.id, $0.name) })
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let books = store.items.filter { item in
            term.isEmpty || item.displayName.localizedStandardContains(term)
                || item.originalFileName.localizedStandardContains(term)
                || item.folderID.flatMap { names[$0] }?.localizedStandardContains(term) == true
                || (store.managedPathsByItemID[item.id] ?? item.directoryPath)?.localizedStandardContains(term) == true
        }
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("分类名称", text: $name)
                        .textFieldStyle(.roundedBorder).accessibilityIdentifier("category-name")
                    if duplicate {
                        Text(L10n.text("请使用非空且不重复的分类名称。")).foregroundStyle(.red)
                    }
                    Text("每本书只属于一个分类。勾选会从原分类移入，取消勾选会移至未分类。原文件不变。")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !store.items.isEmpty {
                        HStack {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("搜索书名、备注或文件夹", text: $query)
                                .accessibilityIdentifier("category-search")
                            if !query.isEmpty {
                                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .accessibilityLabel("清空搜索")
                            }
                        }
                        .padding(10).background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        Text(L10n.text("已选择 %@ 项", String(selection.count))).font(.subheadline.bold())
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .padding()
                if store.items.isEmpty {
                    Spacer()
                } else if books.isEmpty {
                    ContentUnavailableView("没有匹配的书", systemImage: "magnifyingglass")
                } else {
                    List(books) { book in
                        let checked = selection.contains(book.id)
                        Button {
                            if checked { selection.remove(book.id) } else { selection.insert(book.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(checked ? Color.accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(book.displayName).lineLimit(2)
                                    let category = book.folderID.flatMap { names[$0] } ?? L10n.text("未分类")
                                    let path = store.managedPathsByItemID[book.id] ?? book.directoryPath
                                    Text([category, book.format.rawValue.uppercased(), path].compactMap { $0 }.joined(separator: " · "))
                                        .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(book.displayName)
                        .accessibilityAddTraits(checked ? .isSelected : [])
                        .accessibilityIdentifier("category-book-" + book.id.uuidString)
                    }
                    .listStyle(.plain)
                    .scrollDismissesKeyboard(.immediately)
                }
            }
            .navigationTitle(draft.folder == nil ? L10n.text("新建分类") : L10n.text("管理分类"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.folder == nil ? L10n.text("创建") : L10n.text("保存")) { save() }
                        .disabled(trimmed.isEmpty || duplicate || saving)
                        .accessibilityIdentifier("category-save")
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        var folder = draft.folder ?? ShelfFolder(name: trimmed, sortOrder: (store.folders.map(\.sortOrder).max() ?? -1) + 1)
        folder.name = trimmed
        Task { @MainActor in
            defer { saving = false }
            do {
                try await store.saveCategory(folder, adding: selection.subtracting(initial),
                                             removing: initial.subtracting(selection))
                onSaved(folder)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
