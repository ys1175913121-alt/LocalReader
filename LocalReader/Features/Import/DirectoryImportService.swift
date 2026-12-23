import Foundation

struct DirectoryImportResult: Sendable {
    let item: ShelfItem
    let source: ContentSource
    let manifest: PageManifest

    var content: ImportedShelfContent { ImportedShelfContent(item: item, source: source, manifest: manifest) }
}

enum DirectoryImportError: LocalizedError {
    case missingSource

    var errorDescription: String? {
        L10n.text("无法恢复这个文件夹的来源记录。")
    }
}

struct DirectoryImportService: Sendable {
    private struct Inspection: Sendable {
        let bookmarkData: Data
        var manifest: PageManifest
    }

    let repository: any ShelfRepository
    let bookmarkCoder: any BookmarkCoding
    let indexer: any DirectoryIndexing
    let securityScope: SecurityScope

    init(
        repository: any ShelfRepository,
        bookmarkCoder: any BookmarkCoding,
        indexer: any DirectoryIndexing = DirectoryIndexer(),
        securityScope: SecurityScope = .system
    ) {
        self.repository = repository
        self.bookmarkCoder = bookmarkCoder
        self.indexer = indexer
        self.securityScope = securityScope
    }

    func importDirectory(url: URL) async throws -> DirectoryImportResult {
        try await importTree(url: url)[0]
    }

    func importTree(url: URL) async throws -> [DirectoryImportResult] {
        try await importDirectory(url: url, managedRelativePath: nil)
    }

    func importManagedDirectory(
        url: URL,
        relativePath: ManagedRelativePath
    ) async throws -> DirectoryImportResult {
        try await importDirectory(
            url: url,
            managedRelativePath: relativePath.value
        )[0]
    }

    private func importDirectory(
        url: URL,
        managedRelativePath: String?
    ) async throws -> [DirectoryImportResult] {
        let itemID = UUID()
        let sourceID = UUID()
        let inspection = try await inspect(
            url: url,
            shelfItemID: itemID,
            sourceID: sourceID, directOnly: managedRelativePath != nil
        )
        let books = try makeBooks(url: url, managedRelativePath: managedRelativePath, inspection: inspection)
        try await repository.saveDirectoryBooks(books.map(\.content), replacing: nil)
        return books
    }

    struct FolderResult {
        let books: [ImportedShelfContent]
        let failures: [String]
    }

    // Enumerate once, while the picker grant covers the whole tree. Keep the
    // grant until the bookmarks and archive indexes for nested books are ready.
    func importSelection(url: URL, files: FileImportService) async throws -> FolderResult {
        let accessed = securityScope.manager.start(url)
        defer { if accessed { securityScope.manager.stop(url) } }
        var documents: [String] = []
        var books: [ImportedShelfContent] = []
        var failures: [String] = []
        do {
            let manifest = try DirectoryIndexer(recursive: true).index(
                rootURL: url, shelfItemID: UUID(), sourceID: UUID(), documents: &documents
            ) { path in
                failures.append(path + " · " + DirectoryIndexError.enumerationFailed.localizedDescription)
            }
            let inspection = Inspection(bookmarkData: try bookmarkCoder.encode(url: url), manifest: manifest)
            books = try makeBooks(url: url, managedRelativePath: nil, inspection: inspection).map(\.content)
        } catch DirectoryIndexError.noImages where !documents.isEmpty || !failures.isEmpty {
            // A parent may contain only standalone books or inaccessible children.
        }
        for path in documents {
            try Task.checkCancellation()
            do {
                let file = try await files.folderContent(url: url.appendingPathComponent(path),
                                                         displayPath: url.lastPathComponent + "/" + path)
                books.append(file)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(path + " · " + error.localizedDescription)
            }
        }
        let order = NaturalPathSort()
        books.sort { order.compare($0.source.displayLocation, $1.source.displayLocation) == .orderedAscending }
        try await repository.saveDirectoryBooks(books, replacing: nil)
        return FolderResult(books: books, failures: failures)
    }

    private func makeBooks(url: URL, managedRelativePath: String?, inspection: Inspection) throws -> [DirectoryImportResult] {
        let itemID = inspection.manifest.shelfItemID
        let sourceID = inspection.manifest.sourceID
        let now = Date.now
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: .imageDirectory,
            bookmarkData: inspection.bookmarkData,
            secretReference: nil,
            displayLocation: url.lastPathComponent,
            managedRelativePath: managedRelativePath,
            relativeOutputPath: nil,
            archiveAccessMode: nil,
            availability: .available,
            createdAt: now,
            updatedAt: now
        )
        let item = ShelfItem(
            id: itemID,
            bookmarkData: inspection.bookmarkData,
            originalFileName: url.lastPathComponent,
            displayName: url.lastPathComponent,
            fileFingerprint: inspection.manifest.sourceFingerprint,
            format: .unknown,
            sourceKind: .imageDirectory,
            readerKind: .imagePages,
            activeSourceID: sourceID,
            manifestRevision: inspection.manifest.revision,
            indexStatus: .ready,
            folderID: nil,
            status: .available,
            lastOpenedAt: nil,
            createdAt: now
        )

        return try DirectoryBooks.split(item: item, source: source, manifest: inspection.manifest)
    }

    func refreshManagedDirectory(
        item: ShelfItem,
        source: ContentSource,
        url: URL
    ) async throws -> DirectoryImportResult {
        guard item.sourceKind == .imageDirectory,
              source.kind == .imageDirectory,
              source.shelfItemID == item.id,
              source.managedRelativePath != nil
        else {
            throw DirectoryImportError.missingSource
        }

        var inspection = try await inspect(
            url: url,
            shelfItemID: item.id,
            sourceID: source.id, directOnly: true
        )
        let changed = inspection.manifest.sourceFingerprint != item.fileFingerprint
        inspection.manifest.revision = changed
            ? item.manifestRevision + 1
            : item.manifestRevision

        if !changed, item.status == .available, source.availability == .available,
           item.indexStatus == .ready {
            return DirectoryImportResult(item: item, source: source, manifest: inspection.manifest)
        }

        var refreshedItem = item
        refreshedItem.rebindSource(
            originalFileName: item.originalFileName,
            bookmarkData: inspection.bookmarkData,
            fingerprint: inspection.manifest.sourceFingerprint
        )
        refreshedItem.manifestRevision = inspection.manifest.revision
        refreshedItem.indexStatus = .ready

        var refreshedSource = source
        refreshedSource.bookmarkData = inspection.bookmarkData
        refreshedSource.displayLocation = url.lastPathComponent
        refreshedSource.availability = .available
        refreshedSource.updatedAt = .now

        try await repository.save(
            importedContent: ImportedShelfContent(
                item: refreshedItem,
                source: refreshedSource,
                manifest: inspection.manifest
            )
        )
        return DirectoryImportResult(
            item: refreshedItem,
            source: refreshedSource,
            manifest: inspection.manifest
        )
    }

    func rebindDirectory(item: ShelfItem, to url: URL) async throws -> DirectoryImportResult {
        guard item.sourceKind == .imageDirectory,
              let sourceID = item.activeSourceID,
              var source = try await repository.source(id: sourceID)
        else {
            throw DirectoryImportError.missingSource
        }

        var inspection = try await inspect(
            url: url,
            shelfItemID: item.id,
            sourceID: sourceID
        )
        inspection.manifest.revision = item.manifestRevision + 1

        var rebound = item
        rebound.rebindSource(
            originalFileName: url.lastPathComponent,
            bookmarkData: inspection.bookmarkData,
            fingerprint: inspection.manifest.sourceFingerprint
        )
        rebound.manifestRevision = inspection.manifest.revision
        rebound.indexStatus = .ready

        source.bookmarkData = inspection.bookmarkData
        source.managedRelativePath = nil
        source.displayLocation = url.lastPathComponent
        source.availability = .available
        source.updatedAt = .now

        let books = try DirectoryBooks.split(item: rebound, source: source, manifest: inspection.manifest)
        try await repository.saveDirectoryBooks(books.map(\.content), replacing: item.id)
        return books.first { $0.item.id == item.id } ?? books[0]
    }

    private func inspect(
        url: URL,
        shelfItemID: UUID,
        sourceID: UUID, directOnly: Bool = false
    ) async throws -> Inspection {
        let bookmarkCoder = bookmarkCoder
        let indexer: any DirectoryIndexing = directOnly ? DirectoryIndexer(recursive: false) : self.indexer
        let securityScope = securityScope
        let indexingTask = Task.detached(priority: .userInitiated) {
            try securityScope.withAccess(to: url) { scopedURL in
                Inspection(
                    bookmarkData: try bookmarkCoder.encode(url: scopedURL),
                    manifest: try indexer.index(
                        rootURL: scopedURL,
                        shelfItemID: shelfItemID,
                        sourceID: sourceID
                    )
                )
            }
        }
        return try await withTaskCancellationHandler {
            try await indexingTask.value
        } onCancel: {
            indexingTask.cancel()
        }
    }
}
