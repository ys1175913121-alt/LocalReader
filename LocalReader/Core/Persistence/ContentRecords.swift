import Foundation
import GRDB

struct ContentSourceRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "contentSource"

    static func databaseDateEncodingStrategy(
        for column: String
    ) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(
        for column: String
    ) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    var id: String
    var shelfItemID: String
    var kind: String
    var bookmarkData: Data?
    var secretReference: String?
    var displayLocation: String
    var managedRelativePath: String?
    var relativeOutputPath: String?
    var archiveAccessMode: String?
    var availability: String
    var createdAt: Date
    var updatedAt: Date

    init(_ source: ContentSource) {
        id = source.id.uuidString.lowercased()
        shelfItemID = source.shelfItemID.uuidString.lowercased()
        kind = source.kind.rawValue
        bookmarkData = source.bookmarkData
        secretReference = source.secretReference
        displayLocation = source.displayLocation
        managedRelativePath = source.managedRelativePath
        relativeOutputPath = source.relativeOutputPath
        archiveAccessMode = source.archiveAccessMode?.rawValue
        availability = source.availability.rawValue
        createdAt = source.createdAt
        updatedAt = source.updatedAt
    }

    func domain() throws -> ContentSource {
        guard let id = UUID(uuidString: id),
              let shelfItemID = UUID(uuidString: shelfItemID),
              let kind = SourceKind(rawValue: kind),
              let availability = SourceAvailability(rawValue: availability)
        else {
            throw RecordError.invalidRecord
        }
        let archiveAccessMode: ArchiveAccessMode?
        if let storedArchiveAccessMode = self.archiveAccessMode {
            guard let parsedArchiveAccessMode = ArchiveAccessMode(
                rawValue: storedArchiveAccessMode
            ) else {
                throw RecordError.invalidRecord
            }
            archiveAccessMode = parsedArchiveAccessMode
        } else {
            archiveAccessMode = nil
        }

        return ContentSource(
            id: id,
            shelfItemID: shelfItemID,
            kind: kind,
            bookmarkData: bookmarkData,
            secretReference: secretReference,
            displayLocation: displayLocation,
            managedRelativePath: managedRelativePath,
            relativeOutputPath: relativeOutputPath,
            archiveAccessMode: archiveAccessMode,
            availability: availability,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

struct PageManifestRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "pageManifest"

    static func databaseDateEncodingStrategy(
        for column: String
    ) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(
        for column: String
    ) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    var shelfItemID: String
    var sourceID: String
    var revision: Int
    var sourceFingerprint: String
    var pageCount: Int
    var skippedCount: Int
    var generatedAt: Date

    init(_ manifest: PageManifest) {
        shelfItemID = manifest.shelfItemID.uuidString.lowercased()
        sourceID = manifest.sourceID.uuidString.lowercased()
        revision = manifest.revision
        sourceFingerprint = manifest.sourceFingerprint
        pageCount = manifest.pages.count
        skippedCount = manifest.skippedCount
        generatedAt = manifest.generatedAt
    }

    func domain(pages: [PageRecord]) throws -> PageManifest {
        guard let shelfItemID = UUID(uuidString: shelfItemID),
              let sourceID = UUID(uuidString: sourceID)
        else {
            throw RecordError.invalidRecord
        }
        return PageManifest(
            shelfItemID: shelfItemID,
            sourceID: sourceID,
            revision: revision,
            sourceFingerprint: sourceFingerprint,
            pages: pages,
            skippedCount: skippedCount,
            generatedAt: generatedAt
        )
    }
}

struct PageRecordRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "pageRecord"

    static func databaseDateEncodingStrategy(
        for column: String
    ) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(
        for column: String
    ) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    var id: String
    var shelfItemID: String
    var sourceID: String
    var pageIndex: Int
    var relativePath: String
    var chapterPath: String?
    var mediaType: String
    var byteCount: Int64
    var pixelWidth: Int?
    var pixelHeight: Int?
    var sourceLocator: String
    var modifiedAt: Date?
    var checksum: String?

    init(_ page: PageRecord) {
        id = page.id
        shelfItemID = page.shelfItemID.uuidString.lowercased()
        sourceID = page.sourceID.uuidString.lowercased()
        pageIndex = page.pageIndex
        relativePath = page.relativePath
        chapterPath = page.chapterPath
        mediaType = page.mediaType.rawValue
        byteCount = page.byteCount
        pixelWidth = page.pixelWidth
        pixelHeight = page.pixelHeight
        sourceLocator = page.sourceLocator
        modifiedAt = page.modifiedAt
        checksum = page.checksum
    }

    func domain() throws -> PageRecord {
        guard let shelfItemID = UUID(uuidString: shelfItemID),
              let sourceID = UUID(uuidString: sourceID),
              let mediaType = FileFormat(rawValue: mediaType)
        else {
            throw RecordError.invalidRecord
        }
        return PageRecord(
            id: id,
            shelfItemID: shelfItemID,
            sourceID: sourceID,
            pageIndex: pageIndex,
            relativePath: relativePath,
            chapterPath: chapterPath,
            mediaType: mediaType,
            byteCount: byteCount,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            sourceLocator: sourceLocator,
            modifiedAt: modifiedAt,
            checksum: checksum
        )
    }
}
