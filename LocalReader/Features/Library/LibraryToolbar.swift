import SwiftUI
import UniformTypeIdentifiers

extension LibraryView {
    @ToolbarContentBuilder var libraryToolbar: some ToolbarContent {
        if isSelectionMode {
            ToolbarItem(placement: .topBarLeading) {
                Button("全选") { selectedItemIDs = Set(store.visibleItems.map(\.id)) }
                    .accessibilityIdentifier("select-all-library-items")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("完成", action: endSelectionMode)
                    .accessibilityIdentifier("finish-library-selection")
            }
        } else {
            if isWelcome || widthClass == .compact {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
            }
            if hasBooks {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: returnHome) {
                        let title = L10n.text("书桌")
                        if widthClass == .compact && title.count > 6 {
                            Label(title, systemImage: "chevron.up").labelStyle(.iconOnly)
                        } else {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.up")
                                Text(title)
                            }
                        }
                    }.accessibilityIdentifier("return-home")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("全部文件", systemImage: "books.vertical") { selectScope(.all) }
                    Button("最近阅读", systemImage: "clock") { selectScope(.recent) }
                    Button("未分类", systemImage: "tray") { selectScope(.uncategorized) }
                    Button("失联文件", systemImage: "exclamationmark.triangle") { selectScope(.unavailable) }
                    if !store.folders.isEmpty {
                        Section("我的分类") {
                            ForEach(store.folders) { folder in
                                Button(folder.name) { enterFiles(.folder(folder.id)) }
                            }
                        }
                    }
                    if !store.browseHierarchy.root.children.isEmpty {
                        Section("文件夹") {
                            ForEach(store.browseHierarchy.root.children) { folder in
                                Button(folder.name) { store.filter = .all; store.selectedManagedPath = folder.id }
                                    .accessibilityIdentifier("managed-location-\(folder.id)")
                            }
                        }
                    }
                    if !isPrivate {
                        Button("已忽略项目", systemImage: "eye.slash") { router.present(.ignored) }
                            .accessibilityIdentifier("ignored-items")
                    }
                } label: {
                    if isWelcome {
                        HStack(spacing: 9) {
                            Image(systemName: "books.vertical.fill").font(.title3)
                            Text(isPrivate ? L10n.text("隐私书架") : L10n.text("书架")).font(.headline)
                            Image(systemName: "chevron.down").font(.caption2.bold())
                        }
                        .padding(.horizontal, 4)
                    } else {
                        Label(selectedLocationTitle, systemImage: "folder")
                    }
                }
                .accessibilityIdentifier("library-location-menu")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if !store.items.isEmpty {
                    Button("选择", systemImage: "checkmark.circle") { isSelectionMode = true }
                        .accessibilityIdentifier("select-library-items")
                }
                if isPrivate {
                    lockButton("shelf-lock")
                } else if themeStore != nil {
                    Button("设置", systemImage: "gearshape") { router.present(.settings) }
                        .accessibilityIdentifier("open-settings")
                }
                addMenu(identifier: "add-menu")
            }
        }
    }

    func lockButton(_ identifier: String) -> some View {
        Button {
            privacy.lock(window: readerWindow)
        } label: {
            Image(systemName: "lock.fill").frame(minWidth: 36, minHeight: 38)
        }
        .accessibilityLabel("锁定并退出")
        .accessibilityIdentifier(identifier)
    }

    func addMenu(identifier: String) -> some View {
        Menu("添加", systemImage: "plus") {
            Button("打开文件", systemImage: "doc.badge.plus") { router.present(.pick) }
                .accessibilityIdentifier("menu-open-file")
            Button("导入文件夹（含子文件夹）", systemImage: "folder", action: chooseFolder)
                .accessibilityIdentifier("menu-open-folder")
            Divider()
            if let sampleRepository, store.items.filter({ $0.sample != nil }).count < SampleBook.allCases.count {
                Button("恢复内置样书", systemImage: "books.vertical") {
                    perform {
                        try await sampleRepository.installSamples(using: importer, restoring: true)
                        try await store.load()
                        returnHome()
                    }
                }
            }
            Button("新建分类", systemImage: "tag") { router.present(.category(CategoryDraft())) }
                .accessibilityIdentifier("menu-new-category")
            if !isPrivate {
                Button("扫描“本地阅读”文件夹", systemImage: "arrow.clockwise") {
                    Task { await store.checkOnOpen() }
                }
                .disabled(store.isSynchronizing)
                .accessibilityIdentifier("sync-managed-library")
            }
        }
        .accessibilityIdentifier(identifier)
    }

    var sidebarSelection: Binding<LibrarySidebarSelection?> {
        Binding(
            get: {
                if let managedPath = store.selectedManagedPath {
                    return .managedPath(managedPath)
                }
                return .scope(store.selectedScope)
            },
            set: { selection in
                guard selection != nil else { return }
                searching = false
                endSelectionMode()
                store.searchText = ""
                store.filter = .all
                switch selection {
                case .managedPath(let path):
                    store.selectedManagedPath = path
                case .scope(let scope):
                    store.selectedManagedPath = nil
                    store.selectedScope = scope
                case nil:
                    break
                }
            }
        )
    }

    var selectedLocationTitle: String {
        if let path = store.selectedManagedPath {
            return path
        }
        switch store.selectedScope {
        case .all:
            return isPrivate ? L10n.text("隐私书架") : L10n.text("全部文件")
        case .uncategorized:
            return L10n.text("未分类")
        case .recent:
            return L10n.text("最近阅读")
        case .unavailable:
            return L10n.text("失联文件")
        case .folder(let id):
            return store.folders.first(where: { $0.id == id })?.name ?? L10n.text("书架文件夹")
        }
    }

    func selectScope(_ scope: LibraryScope) {
        store.filter = .all
        store.selectedManagedPath = nil
        store.selectedScope = scope
        showDesk = false
    }

    func endSelectionMode() {
        selectedItemIDs.removeAll()
        isSelectionMode = false
    }

    func categorize(_ ids: Set<UUID>, _ folderID: UUID?) {
        guard !ids.isEmpty else { return }
        perform {
            try await store.move(itemIDs: Array(ids), to: folderID)
            endSelectionMode()
            let name = store.folders.first { $0.id == folderID }?.name ?? L10n.text("未分类")
            categoryNotice = L10n.text("已移至「%@」", name)
        }
    }

    func removeSelectedItems() {
        let itemIDs = Array(selectedItemIDs)
        guard !itemIDs.isEmpty else { return }
        perform {
            try await store.remove(itemIDs: itemIDs)
            endSelectionMode()
        }
    }
}
