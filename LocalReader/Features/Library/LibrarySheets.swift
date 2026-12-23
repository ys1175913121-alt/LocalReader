import SwiftUI
import UniformTypeIdentifiers

extension LibraryView {
    @ViewBuilder func sheetContent(_ route: LibraryRouter.Sheet) -> some View {
        switch route {
        case .review(let mode):
            LibraryReview(store: store, mode: mode) { reviewRelocation = $0 }
        case .editor(let book):
            BookEditor(item: book, loader: shelfCoverLoader, store: store)
        case .pick:
            DocumentPicker(
                contentTypes: [.data, .folder],
                allowsMultipleSelection: true,
                onPick: { urls in
                    router.sheet = nil
                    picked(urls)
                },
                onCancel: {
                    router.sheet = nil
                }
            )
        case .folder:
            DocumentPicker(
                contentTypes: [.folder],
                allowsMultipleSelection: false,
                onPick: { urls in
                    router.sheet = nil
                    picked(urls, foldersOnly: true)
                },
                onCancel: {
                    router.sheet = nil
                }
            )
        case .relocate:
            DocumentPicker(
                contentTypes: relocatingItem?.sourceKind == .imageDirectory ? [.folder] : [.item],
                allowsMultipleSelection: false,
                onPick: { urls in
                    router.sheet = nil
                    guard let item = relocatingItem, let url = urls.first, allowed([url]) else {
                        relocatingItem = nil
                        return
                    }
                    relocatingItem = nil
                    perform {
                        if item.archiveLink != nil {
                            try await store.relocateArchive(item, to: url)
                        } else if item.sourceKind == .imageDirectory {
                            _ = try await directoryImporter.rebindDirectory(item: item, to: url)
                        } else {
                            _ = try await relocation.rebind(item: item, to: url)
                        }
                        try await store.refreshAfterRelocation()
                        await store.checkOnOpen()
                    }
                },
                onCancel: {
                    router.sheet = nil
                    relocatingItem = nil
                }
            )
        case .rename(let item):
            let presentation = FileActionPresentation(
                item: item,
                managedRelativePath: store.managedPathsByItemID[item.id]
            )
            RenameSheet(
                item: item,
                changesSourceFile: presentation.canMoveManagedFile
            ) { name in
                perform {
                    if presentation.canMoveManagedFile {
                        try await store.renameManagedFile(item: item, to: name)
                    } else {
                        try await store.rename(itemID: item.id, to: name)
                    }
                }
            }
        case .move(let item):
            if let relativePath = store.managedPathsByItemID[item.id] {
                ManagedFileMoveSheet(
                    item: item,
                    currentRelativePath: relativePath,
                    folderPaths: store.managedFolderPaths
                ) { destination in
                    perform {
                        try await store.moveManagedFile(
                            item: item,
                            toRelativeDirectory: destination
                        )
                    }
                }
            }
        case .category(let draft):
            CategoryEditor(draft: draft, store: store) { folder in
                endSelectionMode()
                enterFiles(.folder(folder.id))
            }
        case .details(let file):
            NavigationStack {
                Form {
                    LabeledContent("文件名", value: file.originalFileName)
                    LabeledContent("格式", value: file.format.rawValue.uppercased())
                    LabeledContent(
                        L10n.text("位置"),
                        value: file.url.deletingLastPathComponent().lastPathComponent
                    )
                }
                .navigationTitle(L10n.text("文件"))
            }
        case .ignored:
            IgnoredItemsView(
                items: store.ignoredSources,
                onRestore: { relativePath in
                    perform {
                        try await store.restoreIgnoredSource(relativePath: relativePath)
                    }
                },
                onClear: { relativePath in
                    perform {
                        try await store.clearIgnoredSource(relativePath: relativePath)
                    }
                }
            )
        case .settings:
            if let themeStore {
                NavigationStack {
                    SettingsView(
                        themeStore: themeStore,
                        assetStore: themeAssetStore
                    )
                }
                .environment(\.locale, L10n.locale)
            }
        }
    }
}
