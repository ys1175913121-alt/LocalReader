import Foundation
import XCTest
@testable import LocalReader

final class ZIPFoundationArchiveReaderTests: XCTestCase {
    func testEnumeratesFileEntries() throws {
        let first = Data("first-page".utf8)
        let second = Data(repeating: 0xA5, count: 64)
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("Chapter 1/001.jpg", first),
            ("Chapter 1/002.png", second)
        ])

        let entries = try ZIPFoundationArchiveReader().entries(in: archiveURL)

        XCTAssertEqual(entries.map(\.path), [
            "Chapter 1/001.jpg",
            "Chapter 1/002.png"
        ])
        XCTAssertEqual(entries.map(\.kind), [.file, .file])
        XCTAssertEqual(entries.map(\.uncompressedSize), [
            Int64(first.count),
            Int64(second.count)
        ])
        XCTAssertTrue(entries.allSatisfy { $0.compressedSize > 0 })
    }

    func testReadsOnlyRequestedPrefix() throws {
        let bytes = Data((0..<128).map(UInt8.init))
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("001.jpg", bytes)
        ])

        let prefix = try ZIPFoundationArchiveReader().prefix(
            of: "001.jpg",
            in: archiveURL,
            byteCount: 16
        )

        XCTAssertEqual(prefix, bytes.prefix(16))
    }

    func testStreamsEntryBytesWithoutMaterializingArchive() throws {
        let bytes = Data(repeating: 0x7B, count: 200_000)
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("001.jpg", bytes)
        ])
        let received = ThreadSafeDataCollector()

        try ZIPFoundationArchiveReader().stream(
            entryPath: "001.jpg",
            from: archiveURL,
            consumer: { received.append($0) }
        )

        XCTAssertEqual(received.data, bytes)
        XCTAssertGreaterThan(received.chunkCount, 1)
    }

    func testMissingEntryReturnsLocalizedAdapterError() throws {
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("001.jpg", Data("page".utf8))
        ])

        XCTAssertThrowsError(
            try ZIPFoundationArchiveReader().stream(
                entryPath: "missing.jpg",
                from: archiveURL,
                consumer: { _ in }
            )
        ) { error in
            XCTAssertEqual(
                error as? ArchiveReadError,
                .missingEntry("missing.jpg")
            )
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }

    func testCorruptArchiveReturnsUnreadableArchive() throws {
        let archiveURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("cbz")
        try Data("not a zip".utf8).write(to: archiveURL)

        XCTAssertThrowsError(
            try ZIPFoundationArchiveReader().entries(in: archiveURL)
        ) { error in
            XCTAssertEqual(error as? ArchiveReadError, .unreadableArchive)
        }
    }
}

private final class ThreadSafeDataCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storedData = Data()
    private var storedChunkCount = 0

    var data: Data {
        lock.withLock { storedData }
    }

    var chunkCount: Int {
        lock.withLock { storedChunkCount }
    }

    func append(_ data: Data) {
        lock.withLock {
            storedData.append(data)
            storedChunkCount += 1
        }
    }
}
