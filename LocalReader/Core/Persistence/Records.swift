import Foundation
import GRDB

struct ShelfFolderRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "shelfFolder"

    var id: String
    var name: String
    var sortOrder: Int
    var createdAt: Date

    init(_ folder: ShelfFolder) {
        id = folder.id.uuidString.lowercased()
        name = folder.name
        sortOrder = folder.sortOrder
        createdAt = folder.createdAt
    }

    func domain() throws -> ShelfFolder {
        guard let id = UUID(uuidString: id) else {
            throw RecordError.invalidUUID
        }
        return ShelfFolder(id: id, name: name, sortOrder: sortOrder, createdAt: createdAt)
    }
}

struct ShelfItemRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "shelfItem"

    var id: String
    var bookmarkData: Data
    var originalFileName: String
    var displayName: String
    var fileFingerprint: String
    var format: String
    var folderID: String?
    var status: String
    var lastOpenedAt: Date?
    var lastPageIndex: Int?
    var lastPageCount: Int?
    var createdAt: Date
    var sourceKind: String
    var readerKind: String
    var activeSourceID: String?
    var manifestRevision: Int
    var indexStatus: String

    init(_ item: ShelfItem) {
        id = item.id.uuidString.lowercased()
        bookmarkData = item.bookmarkData
        originalFileName = item.originalFileName
        displayName = item.displayName
        fileFingerprint = item.fileFingerprint
        format = item.format.rawValue
        folderID = item.folderID?.uuidString.lowercased()
        status = item.status.rawValue
        lastOpenedAt = item.lastOpenedAt
        lastPageIndex = item.readingProgress?.pageIndex
        lastPageCount = item.readingProgress?.pageCount
        createdAt = item.createdAt
        sourceKind = item.sourceKind.rawValue
        readerKind = item.readerKind.rawValue
        activeSourceID = item.activeSourceID?.uuidString.lowercased()
        manifestRevision = item.manifestRevision
        indexStatus = item.indexStatus.rawValue
    }

    func domain() throws -> ShelfItem {
        guard let id = UUID(uuidString: id),
              let format = FileFormat(rawValue: format),
              let status = ShelfItemStatus(rawValue: status),
              let sourceKind = SourceKind(rawValue: sourceKind),
              let readerKind = ReaderKind(rawValue: readerKind),
              manifestRevision >= 0,
              let indexStatus = IndexStatus(rawValue: indexStatus)
        else {
            throw RecordError.invalidRecord
        }
        let activeSourceID: UUID?
        if let storedActiveSourceID = self.activeSourceID {
            guard let parsedActiveSourceID = UUID(uuidString: storedActiveSourceID) else {
                throw RecordError.invalidRecord
            }
            activeSourceID = parsedActiveSourceID
        } else {
            activeSourceID = nil
        }

        var item = ShelfItem(
            id: id,
            bookmarkData: bookmarkData,
            originalFileName: originalFileName,
            displayName: displayName,
            fileFingerprint: fileFingerprint,
            format: format,
            sourceKind: sourceKind,
            readerKind: readerKind,
            activeSourceID: activeSourceID,
            manifestRevision: manifestRevision,
            indexStatus: indexStatus,
            folderID: folderID.flatMap(UUID.init(uuidString:)),
            status: status,
            lastOpenedAt: lastOpenedAt,
            createdAt: createdAt
        )
        if let lastPageIndex, let lastPageCount {
            item.readingProgress = ReadingProgress(pageIndex: lastPageIndex, pageCount: lastPageCount)
        }
        return item
    }
}

enum RecordError: Error {
    case invalidUUID
    case invalidRecord
}
