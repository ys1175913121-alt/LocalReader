import CryptoKit
import Foundation
import XCTest
@testable import LocalReader

final class ArchiveIndexerTests: XCTestCase {
    func testIndexesImagesInNaturalPathOrderAndSkipsMetadata() throws {
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("Chapter 10/010.jpg", jpegPrefix()),
            ("Chapter 2/002.png", pngPrefix()),
            ("notes.txt", Data("skip".utf8)),
            ("__MACOSX/._001.jpg", jpegPrefix())
        ])
        let sourceID = UUID()

        let manifest = try ArchiveIndexer().index(
            archiveURL: archiveURL,
            shelfItemID: UUID(),
            sourceID: sourceID,
            revision: 1
        )

        XCTAssertEqual(
            manifest.pages.map(\.relativePath),
            ["Chapter 2/002.png", "Chapter 10/010.jpg"]
        )
        XCTAssertEqual(manifest.pages.map(\.pageIndex), [0, 1])
        XCTAssertEqual(manifest.pages.map(\.chapterPath), ["Chapter 2", "Chapter 10"])
        XCTAssertEqual(manifest.pages.map(\.sourceLocator), manifest.pages.map(\.relativePath))
        XCTAssertEqual(manifest.skippedCount, 2)
        XCTAssertEqual(manifest.pages.map(\.byteCount), [Int64(pngPrefix().count), Int64(jpegPrefix().count)])
    }

    func testManifestIDsAndFingerprintAreStableForSameArchiveSnapshot() throws {
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("001.jpg", jpegPrefix()),
            ("002.jpg", jpegPrefix())
        ])
        let shelfItemID = UUID()
        let sourceID = UUID()
        let indexer = ArchiveIndexer()

        let first = try indexer.index(
            archiveURL: archiveURL,
            shelfItemID: shelfItemID,
            sourceID: sourceID,
            revision: 3
        )
        let second = try indexer.index(
            archiveURL: archiveURL,
            shelfItemID: shelfItemID,
            sourceID: sourceID,
            revision: 3
        )

        XCTAssertEqual(first.pages.map(\.id), second.pages.map(\.id))
        XCTAssertEqual(first.sourceFingerprint, second.sourceFingerprint)
        XCTAssertEqual(first.revision, 3)
    }

    func testEmptyImageArchiveThrowsNoImages() throws {
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("notes.txt", Data("no pages".utf8))
        ])

        XCTAssertThrowsError(
            try ArchiveIndexer().index(
                archiveURL: archiveURL,
                shelfItemID: UUID(),
                sourceID: UUID(),
                revision: 1
            )
        ) { error in
            XCTAssertEqual(error as? ArchiveIndexError, .noImages)
        }
    }

    func testRejectsUnsafePathsAndSymbolicLinks() {
        let unsafeReader = ArchiveIndexerReaderSpy(entries: [
            ArchiveEntryDescriptor(
                path: "../001.jpg",
                compressedSize: 10,
                uncompressedSize: 10,
                checksum: 1,
                kind: .file
            )
        ])
        XCTAssertThrowsError(
            try ArchiveIndexer(reader: unsafeReader).index(
                archiveURL: URL(fileURLWithPath: "/tmp/book.cbz"),
                shelfItemID: UUID(),
                sourceID: UUID(),
                revision: 1
            )
        ) { error in
            XCTAssertEqual(error as? ArchiveIndexError, .unsafePath)
        }

        let symbolicLinkReader = ArchiveIndexerReaderSpy(entries: [
            ArchiveEntryDescriptor(
                path: "001.jpg",
                compressedSize: 10,
                uncompressedSize: 10,
                checksum: 1,
                kind: .symbolicLink
            )
        ])
        XCTAssertThrowsError(
            try ArchiveIndexer(reader: symbolicLinkReader).index(
                archiveURL: URL(fileURLWithPath: "/tmp/book.cbz"),
                shelfItemID: UUID(),
                sourceID: UUID(),
                revision: 1
            )
        ) { error in
            XCTAssertEqual(error as? ArchiveIndexError, .symbolicLink)
        }
    }

    func testRejectsEntriesThatExceedConfiguredArchiveLimits() {
        let reader = ArchiveIndexerReaderSpy(entries: [
            ArchiveEntryDescriptor(
                path: "001.jpg",
                compressedSize: 1,
                uncompressedSize: 2,
                checksum: 1,
                kind: .file
            )
        ])
        let limits = ArchiveLimits(
            maximumEntryCount: 10,
            maximumExpandedBytes: 10,
            maximumExpansionRatio: 1.5,
            maximumPageBytes: 10
        )

        XCTAssertThrowsError(
            try ArchiveIndexer(reader: reader, limits: limits).index(
                archiveURL: URL(fileURLWithPath: "/tmp/book.cbz"),
                shelfItemID: UUID(),
                sourceID: UUID(),
                revision: 1
            )
        ) { error in
            XCTAssertEqual(error as? ArchiveIndexError, .expansionRatioLimit)
        }
    }
}

private extension ArchiveIndexerTests {
    func jpegPrefix() -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
    }

    func pngPrefix() -> Data {
        Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }
}

private final class ArchiveIndexerReaderSpy: ArchiveReading, @unchecked Sendable {
    let storedEntries: [ArchiveEntryDescriptor]

    init(entries: [ArchiveEntryDescriptor]) {
        storedEntries = entries
    }

    func entries(in archiveURL: URL) throws -> [ArchiveEntryDescriptor] {
        storedEntries
    }

    func prefix(of entryPath: String, in archiveURL: URL, byteCount: Int) throws -> Data {
        Data([0xFF, 0xD8, 0xFF])
    }

    func stream(
        entryPath: String,
        from archiveURL: URL,
        consumer: @Sendable (Data) throws -> Void
    ) throws {
        try consumer(Data())
    }
}
