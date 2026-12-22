import SwiftUI

enum LibrarySidebarSelection: Hashable {
    case scope(LibraryScope)
    case managedPath(String)
}

struct LibrarySidebar: View {
    @Binding var selection: LibrarySidebarSelection?
    let folders: [ShelfFolder]
    let managedHierarchy: ManagedLibraryHierarchy

    var body: some View {
        List(selection: $selection) {
            Label("全部文件", systemImage: "books.vertical")
                .tag(LibrarySidebarSelection.scope(.all))
            Label("未分类", systemImage: "tray")
                .tag(LibrarySidebarSelection.scope(.uncategorized))
            Label("最近阅读", systemImage: "clock")
                .tag(LibrarySidebarSelection.scope(.recent))
            Label("失联文件", systemImage: "exclamationmark.triangle")
                .tag(LibrarySidebarSelection.scope(.unavailable))

            if !managedHierarchy.root.children.isEmpty {
                Section("文件夹") {
                    ForEach(managedHierarchy.root.children) { node in
                        ManagedFolderRow(node: node, selection: $selection)
                    }
                }
            }

            if !folders.isEmpty {
                Section("书架文件夹") {
                    ForEach(folders) { folder in
                        Label(folder.name, systemImage: "folder")
                            .tag(LibrarySidebarSelection.scope(.folder(folder.id)))
                    }
                }
            }
        }
        .navigationTitle(L10n.text("目录"))
    }
}

private struct ManagedFolderRow: View {
    let node: ManagedLibraryHierarchy.Node
    @Binding var selection: LibrarySidebarSelection?
    @State private var isExpanded = false

    var body: some View {
        if node.children.isEmpty {
            Button {
                selection = .managedPath(node.id)
            } label: {
                folderLabel
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("managed-folder-\(node.id)")
            .tag(LibrarySidebarSelection.managedPath(node.id))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        selection = .managedPath(node.id)
                    } label: {
                        folderLabel
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("managed-folder-\(node.id)")

                    Button {
                        isExpanded.toggle()
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(isExpanded ? L10n.text("收起 %@", node.name) : L10n.text("展开 %@", node.name))
                    .accessibilityIdentifier("toggle-managed-folder-\(node.id)")
                }

                if isExpanded {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(node.children) { child in
                            ManagedFolderRow(node: child, selection: $selection)
                        }
                    }
                    .padding(.leading, 20)
                }
            }
            .tag(LibrarySidebarSelection.managedPath(node.id))
        }
    }

    private var folderLabel: some View {
        Label(node.name, systemImage: "folder")
    }
}
