import SwiftUI
import UniformTypeIdentifiers

extension LibraryView {
    func allowed(_ urls: [URL]) -> Bool {
        guard isPrivate else { return true }
        do {
            for url in urls { try PrivateVault.validateSource(url, publicRoot: privacy.publicRoot) }
            return true
        } catch {
            store.report(error)
            return false
        }
    }

    func picked(_ urls: [URL], foldersOnly: Bool = false) {
        let selection = ImportSelection(urls, foldersOnly: foldersOnly)
        guard allowed(selection.files + selection.folders) else { return }
        let sets = SevenZipSource.groups(selection.files)
        if !sets.isEmpty {
            let others = ImportSelection(selection.folders + selection.files.filter { SevenZipSource.partBase($0) == nil })
            let hasOthers = !others.folders.isEmpty || !others.files.isEmpty
            presentArchive(SevenZipSelection(sets: sets, otherFiles: hasOthers ? others : nil))
        } else if selection.files.isEmpty, selection.folders.count == 1, let folder = selection.folders.first {
            Task {
                let scan = await Task.detached { SevenZipSource.scan(folder) }.value
                if scan.sets.isEmpty { startImport(selection) }
                else { presentArchive(SevenZipSelection(sets: scan.sets, otherFiles: scan.mixed ? selection : nil)) }
            }
        } else if !selection.files.isEmpty {
            pendingSelection = selection
            showOpenMode = true
        } else if !selection.folders.isEmpty {
            startImport(selection)
        }
    }

    // Catalyst can finish its document-picker sheet before calling didPick.
    // Use the picker result directly and let the system panel finish closing.
    func presentArchive(_ input: SevenZipSelection) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, router.idle else { return }
            router.open(.archive(input))
        }
    }

    func chooseFolder() {
        if FolderPickerGuidance.shouldPresent(hasCompletedSelection: hasCompletedImageFolderSelection) {
            showFolderPickerGuidance = true
        } else {
            router.present(.folder)
        }
    }

    func relocate(_ item: ShelfItem) {
        relocatingItem = item
        router.present(.relocate)
    }

    func startImport(_ selection: ImportSelection, splitArchives: Bool = false) {
        guard importTask == nil else { return }
        let destination = showDesk ? nil : store.currentCategory
        importTask = Task { @MainActor in
            defer { importTask = nil }
            var failures: [String] = []
            var importedIDs: [UUID] = []
            var parent: String?
            for url in selection.folders {
                do {
                    try Task.checkCancellation()
                    let result = try await directoryImporter.importSelection(url: url, files: importer)
                    failures.append(contentsOf: result.failures)
                    guard !result.books.isEmpty else { continue }
                    hasCompletedImageFolderSelection = true
                    importedIDs.append(contentsOf: result.books.map { $0.item.id })
                    if selection.folders.count == 1, selection.files.isEmpty,
                       result.books.contains(where: { $0.source.displayLocation.contains("/") }) {
                        parent = url.lastPathComponent
                    }
                } catch is CancellationError {
                    break
                } catch {
                    failures.append(url.lastPathComponent + " · " + error.localizedDescription)
                }
            }
            for url in selection.files {
                do {
                    try Task.checkCancellation()
                    if splitArchives {
                        importedIDs += try await importer.addArchiveFolders(url: url)
                    } else if let item = try await importer.open(url: url, mode: .addToShelf).shelfItem {
                        importedIDs.append(item.id)
                    }
                } catch is CancellationError {
                    break
                } catch {
                    failures.append(url.lastPathComponent + " · " + error.localizedDescription)
                }
            }
            do {
                // A cancelled batch can still contain previously committed books.
                let imported = !importedIDs.isEmpty
                if imported {
                    if let destination, store.folders.contains(where: { $0.id == destination.id }) {
                        do {
                            try await Task { try await store.move(itemIDs: importedIDs, to: destination.id) }.value
                            enterFiles(.folder(destination.id))
                        } catch {
                            try await store.load()
                            throw error
                        }
                    } else {
                        try await Task { try await store.load() }.value
                        enterFiles(.all)
                        if let parent { store.showImportedFolder(parent) }
                    }
                    store.checkForNameMatches(imported: Set(importedIDs))
                }
                if !failures.isEmpty {
                    let message = L10n.text("有 %@ 项未导入。", String(failures.count)) + "\n" + failures.prefix(3).joined(separator: "\n")
                    if imported { importWarning = message } else { store.lastError = message }
                }
            } catch {
                store.report(error)
            }
        }
    }
}
