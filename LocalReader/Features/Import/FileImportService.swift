import CryptoKit
import Foundation

enum FileOpenMode: Sendable {
    case temporary
    case addToShelf
}

enum FileImportError: LocalizedError, Equatable {
    case missingSource
    case sourceKindChanged
    case formatChanged

    var errorDescription: String? {
        switch self {
        case .missingSource:
            L10n.text("无法恢复这个文件的来源记录。")
        case .sourceKindChanged:
            L10n.text("文件类型已经改变，请先从书架移除旧记录。")
        case .formatChanged:
            L10n.text("文件格式已经改变，请先从书架移除旧记录。")
        }
    }
}

struct OpenedFile: Identifiable, Sendable {
    let url: URL
    let format: FileFormat
    let originalFileName: String

    var id: String {
        url.absoluteString
    }
}

struct FileImportResult: Sendable {
    let openedFile: OpenedFile
    let shelfItem: ShelfItem?
}

struct FileImportService: Sendable {
    private struct Inspection: Sendable {
        let format: FileFormat
        let bookmark: Data
        let fingerprint: String
    }

    let repository: any ShelfRepository
    let bookmarkCoder: any BookmarkCoding
    let archiveIndexer: any ArchiveIndexing
    let securityScope: SecurityScope

    init(
        repository: any ShelfRepository,
        bookmarkCoder: any BookmarkCoding,
        archiveIndexer: any ArchiveIndexing = ArchiveIndexer(),
        securityScope: SecurityScope = .system
    ) {
        self.repository = repository
        self.bookmarkCoder = bookmarkCoder
        self.archiveIndexer = archiveIndexer
        self.securityScope = securityScope
    }

    func open(url: URL, mode: FileOpenMode) async throws -> FileImportResult {
        try await open(url: url, mode: mode, managedRelativePath: nil)
    }

    @discardableResult
    func addArchiveFolders(url: URL) async throws -> [UUID] {
        let content = try await folderContent(url: url, displayPath: url.lastPathComponent)
        guard content.item.format.isComicArchive, let manifest = content.manifest else {
            throw ArchiveReadError.unreadableArchive
        }
        let books = try DirectoryBooks.split(item: content.item, source: content.source, manifest: manifest)
        try await repository.saveDirectoryBooks(books.map(\.content), replacing: nil)
        return books.map { $0.content.item.id }
    }

    func importManagedFile(
        url: URL,
        relativePath: ManagedRelativePath
    ) async throws -> FileImportResult {
        try await open(
            url: url,
            mode: .addToShelf,
            managedRelativePath: relativePath.value
        )
    }

    func refreshManagedFile(
        item: ShelfItem,
        source: ContentSource,
        url: URL
    ) async throws -> FileImportResult {
        guard item.sourceKind == .archive
            || (item.sourceKind == .localFile && (item.supportsTextCount || item.format.isWordDocument)),
              source.kind == item.sourceKind,
              source.shelfItemID == item.id,
              item.activeSourceID == source.id,
              source.managedRelativePath != nil
        else {
            throw FileImportError.missingSource
        }

        let inspected = try inspect(url: url)
        guard inspected.format == item.format else {
            throw FileImportError.formatChanged
        }

        let openedFile = OpenedFile(
            url: url,
            format: inspected.format,
            originalFileName: url.lastPathComponent
        )
        let manifest: PageManifest?
        if inspected.format.isComicArchive {
            manifest = try await indexArchive(
                url: url,
                shelfItemID: item.id,
                sourceID: source.id,
                revision: max(item.manifestRevision + 1, 1)
            )
        } else {
            manifest = nil
        }

        var refreshedItem = item
        refreshedItem.rebindSource(
            originalFileName: item.originalFileName,
            bookmarkData: inspected.bookmark,
            fingerprint: inspected.fingerprint
        )
        refreshedItem.manifestRevision = manifest?.revision ?? item.manifestRevision
        refreshedItem.indexStatus = manifest == nil ? item.indexStatus : .ready

        var refreshedSource = source
        refreshedSource.bookmarkData = inspected.bookmark
        refreshedSource.displayLocation = url.lastPathComponent
        refreshedSource.availability = .available
        refreshedSource.updatedAt = .now

        try await repository.saveManagedMutation(
            item: refreshedItem,
            source: refreshedSource,
            manifest: manifest
        )
        return FileImportResult(
            openedFile: openedFile,
            shelfItem: refreshedItem
        )
    }

    private func open(
        url: URL,
        mode: FileOpenMode,
        managedRelativePath: String?
    ) async throws -> FileImportResult {
        let inspected = try inspect(url: url)

        let openedFile = OpenedFile(
            url: url,
            format: inspected.format,
            originalFileName: url.lastPathComponent
        )
        guard mode == .addToShelf else {
            return FileImportResult(openedFile: openedFile, shelfItem: nil)
        }

        let content = try await buildContent(
            url: url, inspected: inspected, managedRelativePath: managedRelativePath
        )
        try await repository.save(importedContent: content)
        return FileImportResult(openedFile: openedFile, shelfItem: content.item)
    }

    func temporarySession(url: URL) async throws -> ReaderSession {
        let content = try await buildContent(
            url: url, inspected: inspect(url: url), managedRelativePath: nil
        )
        let pages: ReaderSessionContent
        if content.item.format == .pdf {
            pages = .pdf
        } else if content.item.format.isBookText {
            pages = try securityScope.withAccess(to: url) { .book(try BookText.load($0, format: content.item.format)) }
        } else if content.item.format.isWordDocument {
            pages = .quickLook
        } else if let manifest = content.manifest, !manifest.pages.isEmpty {
            pages = .image(manifest)
        } else {
            throw ReaderPreparationError.unsupportedReader
        }
        return ReaderSession(
            item: content.item, source: content.source, content: pages,
            sourceURL: url, initialPageIndex: 0, isTemporary: true
        )
    }

    func folderContent(url: URL, displayPath: String) async throws -> ImportedShelfContent {
        let result = try await buildContent(url: url, inspected: inspect(url: url), managedRelativePath: nil)
        var source = result.source
        source.displayLocation = displayPath
        return ImportedShelfContent(item: result.item, source: source, manifest: result.manifest)
    }

    func sampleContent(_ book: SampleBook) async throws -> ImportedShelfContent {
        let url = try book.url
        let inspection = Inspection(format: book == .night ? .cbz : .pdf, bookmark: book.bookmark,
                                    fingerprint: try FileFingerprint.make(url: url))
        return try await buildContent(url: url, inspected: inspection, managedRelativePath: nil)
    }

    private func buildContent(
        url: URL, inspected: Inspection, managedRelativePath: String?
    ) async throws -> ImportedShelfContent {
        let itemID = UUID()
        let sourceID = UUID()
        let now = Date.now
        let sourceKind = inspected.format.defaultSourceKind
        let isSingleImage = sourceKind == .localFile && inspected.format.isImage
        let isDirectReadableArchive = inspected.format.isComicArchive
        let item = ShelfItem(
            id: itemID,
            bookmarkData: inspected.bookmark,
            originalFileName: url.lastPathComponent,
            displayName: url.deletingPathExtension().lastPathComponent,
            fileFingerprint: inspected.fingerprint,
            format: inspected.format,
            sourceKind: sourceKind,
            readerKind: inspected.format.defaultReaderKind,
            activeSourceID: sourceID,
            manifestRevision: 0,
            indexStatus: .idle,
            folderID: nil,
            status: .available,
            lastOpenedAt: nil,
            createdAt: now
        )
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: sourceKind,
            bookmarkData: inspected.bookmark,
            secretReference: nil,
            displayLocation: url.lastPathComponent,
            managedRelativePath: managedRelativePath,
            relativeOutputPath: nil,
            archiveAccessMode: sourceKind == .archive ? .direct : nil,
            availability: .available,
            createdAt: now,
            updatedAt: now
        )
        let finalManifest: PageManifest?
        if isDirectReadableArchive {
            finalManifest = try await indexArchive(
                url: url,
                shelfItemID: itemID,
                sourceID: sourceID,
                revision: 1,
                generatedAt: now
            )
        } else if isSingleImage {
            finalManifest = SingleImageManifest.make(item: item, source: source, generatedAt: now)
        } else {
            finalManifest = nil
        }
        var persistedItem = item
        persistedItem.manifestRevision = finalManifest?.revision ?? item.manifestRevision
        persistedItem.indexStatus = finalManifest == nil ? .idle : .ready
        return ImportedShelfContent(item: persistedItem, source: source, manifest: finalManifest)
    }

    private func inspect(url: URL) throws -> Inspection {
        try securityScope.withAccess(to: url) { scopedURL in
            let handle = try FileHandle(forReadingFrom: scopedURL)
            defer { try? handle.close() }
            let prefix = try handle.read(upToCount: 16) ?? Data()

            return Inspection(
                format: FormatSniffer.detect(
                    prefix: prefix,
                    fileExtension: scopedURL.pathExtension
                ),
                bookmark: try bookmarkCoder.encode(url: scopedURL),
                fingerprint: try FileFingerprint.make(url: scopedURL)
            )
        }
    }

    private func indexArchive(
        url: URL,
        shelfItemID: UUID,
        sourceID: UUID,
        revision: Int,
        generatedAt: Date = .now
    ) async throws -> PageManifest {
        let indexer = archiveIndexer
        let securityScope = securityScope
        let indexingTask = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try securityScope.withAccess(to: url) { scopedURL in
                try indexer.index(
                    archiveURL: scopedURL,
                    shelfItemID: shelfItemID,
                    sourceID: sourceID,
                    revision: revision,
                    generatedAt: generatedAt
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

enum FileFingerprint {
    static func make(url: URL) throws -> String {
        let values = try url.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey]
        )
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let prefix = try handle.read(upToCount: 65_536) ?? Data()
        let digest = SHA256.hash(data: prefix)
            .map { String(format: "%02x", $0) }
            .joined()
        let size = values.fileSize ?? 0
        let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(size):\(modified):\(digest)"
    }
}
