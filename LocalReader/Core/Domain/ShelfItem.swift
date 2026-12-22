import Foundation

struct ReadingProgress: Equatable, Sendable {
    let pageIndex: Int
    let pageCount: Int

    init?(pageIndex: Int, pageCount: Int) {
        guard pageCount > 0 else { return nil }
        self.pageCount = pageCount
        self.pageIndex = min(max(0, pageIndex), pageCount - 1)
    }

    var fraction: Double { Double(pageIndex + 1) / Double(pageCount) }
    var isFinished: Bool { pageIndex == pageCount - 1 }
    var pageLabel: String { L10n.text("第 %@ 页，共 %@ 页", String(pageIndex + 1), String(pageCount)) }
}

enum ShelfItemStatus: String, Codable, Sendable {
    case available
    case unavailable
    case indexing
    case failed
}

struct ShelfItem: Identifiable, Equatable, Sendable {
    let id: UUID
    var bookmarkData: Data
    private(set) var originalFileName: String
    var displayName: String
    var fileFingerprint: String
    var format: FileFormat
    var folderID: UUID?
    var status: ShelfItemStatus
    var lastOpenedAt: Date?
    var readingProgress: ReadingProgress?
    var coverRevision: String?
    var directoryPath: String?
    var totalPages: Int?
    var characterCount: Int?
    var originalTitle: String {
        sourceKind == .imageDirectory ? originalFileName : (originalFileName as NSString).deletingPathExtension
    }
    var supportsTextCount: Bool { format == .pdf || format.isBookText }
    var isComic: Bool { sourceKind == .imageDirectory || format.isComicArchive }
    let createdAt: Date
    var sourceKind: SourceKind
    var readerKind: ReaderKind
    var activeSourceID: UUID?
    var manifestRevision: Int
    var indexStatus: IndexStatus

    init(
        id: UUID,
        bookmarkData: Data,
        originalFileName: String,
        displayName: String,
        fileFingerprint: String,
        format: FileFormat,
        sourceKind: SourceKind = .localFile,
        readerKind: ReaderKind = .quickLook,
        activeSourceID: UUID? = nil,
        manifestRevision: Int = 0,
        indexStatus: IndexStatus = .idle,
        folderID: UUID? = nil,
        status: ShelfItemStatus,
        lastOpenedAt: Date? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.bookmarkData = bookmarkData
        self.originalFileName = originalFileName
        self.displayName = displayName
        self.fileFingerprint = fileFingerprint
        self.format = format
        self.folderID = folderID
        self.status = status
        self.lastOpenedAt = lastOpenedAt
        self.createdAt = createdAt
        self.sourceKind = sourceKind
        self.readerKind = readerKind
        self.activeSourceID = activeSourceID
        self.manifestRevision = manifestRevision
        self.indexStatus = indexStatus
    }

    mutating func rename(to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { displayName = trimmed }
    }

    mutating func move(to folderID: UUID?) {
        self.folderID = folderID
    }

    mutating func rebindSource(
        originalFileName: String,
        bookmarkData: Data,
        fingerprint: String
    ) {
        self.originalFileName = originalFileName
        self.bookmarkData = bookmarkData
        self.fileFingerprint = fingerprint
        self.status = .available
    }
}
