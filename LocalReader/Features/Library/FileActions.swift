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
            Menu("移动到书架文件夹", systemImage: "books.vertical") {
                Button("未分类") {
                    onMove(nil)
                }
                ForEach(folders) { folder in
                    Button(folder.name) {
                        onMove(folder.id)
                    }
                }
            }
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

struct NewFolderSheet: View {
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("文件夹名称", text: $name)
            }
            .navigationTitle(L10n.text("新建文件夹"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        onSave(name)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
