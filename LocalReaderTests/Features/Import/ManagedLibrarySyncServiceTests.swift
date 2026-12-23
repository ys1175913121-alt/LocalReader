import Foundation
import XCTest
import ZIPFoundation
@testable import LocalReader

final class ManagedLibrarySyncServiceTests: XCTestCase {
    func testSyncImportsTopLevelCBZAndImageDirectory() async throws {
        let root = try makeTemporaryRoot()
        try writeTestCBZ(to: root.appendingPathComponent("Book.cbz"))
        try writeTestPNG(to: root.appendingPathComponent("Album/1.png"))
        let (service, repository) = try makeService(rootURL: root)

        let result = await service.synchronize()

        XCTAssertEqual(result.importedCount, 2)
        XCTAssertEqual(result.updatedCount, 0)
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertTrue(result.failures.isEmpty)
        let items = try await repository.items()
        XCTAssertEqual(items.count, 2)
        let archive = try XCTUnwrap(items.first { $0.originalFileName == "Book.cbz" })
        XCTAssertEqual(archive.totalPages, 1)
        XCTAssertNil(archive.readingProgress)
        XCTAssertEqual(archive.format, .cbz)
        XCTAssertEqual(archive.sourceKind, .archive)
        let sources = try await repository.managedSources()
        XCTAssertEqual(Set(sources.compactMap(\.managedRelativePath)), ["Album", "Book.cbz"])
        let directory = try XCTUnwrap(items.first { $0.originalFileName == "Album" })
        XCTAssertEqual(directory.totalPages, 1)
        let storedManifest = try await repository.manifest(shelfItemID: directory.id)
        let manifest = try XCTUnwrap(storedManifest)
        XCTAssertEqual(manifest.pages.map(\.relativePath), ["1.png"])
    }

    func testRepeatedSyncDoesNotDuplicateEntries() async throws {
        let root = try makeTemporaryRoot()
        try writeTestCBZ(to: root.appendingPathComponent("Book.cbz"))
        try writeTestPNG(to: root.appendingPathComponent("Album/1.png"))
        let (service, repository) = try makeService(rootURL: root)

        _ = await service.synchronize()
        let repeated = await service.synchronize()

        XCTAssertEqual(repeated.importedCount, 0)
        XCTAssertEqual(repeated.updatedCount, 0)
        XCTAssertEqual(repeated.skippedCount, 2)
        XCTAssertTrue(repeated.failures.isEmpty)
        let items = try await repository.items()
        let sources = try await repository.managedSources()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(sources.count, 2)
    }

    func testChangedManagedCBZRefreshesManifestAndPreservesShelfIdentity() async throws {
        let root = try makeTemporaryRoot()
        let fileURL = root.appendingPathComponent("Book.cbz")
        try writeTestCBZ(to: fileURL, entryPath: "001.png")
        let (service, repository) = try makeService(rootURL: root)

        _ = await service.synchronize()
        let importedItems = try await repository.items()
        let original = try XCTUnwrap(importedItems.first)
        let originalSourceID = try XCTUnwrap(original.activeSourceID)
        let originalRevision = original.manifestRevision

        try writeTestCBZ(to: fileURL, entryPath: "002.png")
        let refreshed = await service.synchronize()

        XCTAssertEqual(refreshed.importedCount, 0)
        XCTAssertEqual(refreshed.updatedCount, 1)
        XCTAssertTrue(refreshed.failures.isEmpty)
        let updatedItem = try await repository.item(id: original.id)
        let updated = try XCTUnwrap(updatedItem)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.activeSourceID, originalSourceID)
        XCTAssertEqual(updated.manifestRevision, originalRevision + 1)
        let storedManifest = try await repository.manifest(shelfItemID: original.id)
        let manifest = try XCTUnwrap(storedManifest)
        XCTAssertEqual(manifest.revision, originalRevision + 1)
        XCTAssertEqual(manifest.pages.map(\.relativePath), ["002.png"])
    }

    func testSyncSkipsIgnoredPath() async throws {
        let root = try makeTemporaryRoot()
        let fileURL = root.appendingPathComponent("Book.cbz")
        try writeTestCBZ(to: fileURL)
        let (service, repository) = try makeService(rootURL: root)
        _ = await service.synchronize()
        let importedItems = try await repository.items()
        let itemID = try XCTUnwrap(importedItems.first?.id)
        try await repository.remove(itemIDs: [itemID])

        let repeated = await service.synchronize()

        XCTAssertEqual(repeated.importedCount, 0)
        XCTAssertEqual(repeated.skippedCount, 1)
        XCTAssertTrue(repeated.failures.isEmpty)
        let remainingItems = try await repository.items()
        let ignored = try await repository.ignoredManagedSources()
        XCTAssertTrue(remainingItems.isEmpty)
        XCTAssertEqual(ignored.map(\.relativePath), ["Book.cbz"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testSyncMarksMissingManagedEntryUnavailableAndRestoresIt() async throws {
        let root = try makeTemporaryRoot()
        let fileURL = root.appendingPathComponent("Book.cbz")
        try writeTestCBZ(to: fileURL)
        let (service, repository) = try makeService(rootURL: root)
        _ = await service.synchronize()
        let importedItems = try await repository.items()
        let original = try XCTUnwrap(importedItems.first)
        let sourceID = try XCTUnwrap(original.activeSourceID)
        try FileManager.default.removeItem(at: fileURL)

        let missing = await service.synchronize()

        let missingItem = try await repository.item(id: original.id)
        let missingSource = try await repository.source(id: sourceID)
        XCTAssertEqual(missing.updatedCount, 1)
        XCTAssertEqual(missingItem?.status, .unavailable)
        XCTAssertEqual(missingSource?.availability, .unavailable)

        try writeTestCBZ(to: fileURL)
        let restored = await service.synchronize()

        let restoredItems = try await repository.items()
        let restoredItem = try await repository.item(id: original.id)
        let restoredSource = try await repository.source(id: sourceID)
        XCTAssertEqual(restored.updatedCount, 1)
        XCTAssertEqual(restoredItems.map(\.id), [original.id])
        XCTAssertEqual(restoredItem?.status, .available)
        XCTAssertEqual(restoredSource?.availability, .available)
    }

    func testOneFailureDoesNotPreventOtherEntriesFromImporting() async throws {
        let root = try makeTemporaryRoot()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Broken"),
            withIntermediateDirectories: true
        )
        let goodURL = root.appendingPathComponent("Good.cbz")
        try writeTestCBZ(to: goodURL)
        let scanner = FixedManagedLibraryScanner(candidates: [
            ManagedLibraryCandidate(
                url: root.appendingPathComponent("Broken"),
                relativePath: "Broken",
                kind: .directory
            ),
            ManagedLibraryCandidate(
                url: goodURL,
                relativePath: "Good.cbz",
                kind: .file
            )
        ])
        let (service, repository) = try makeService(rootURL: root, scanner: scanner)

        let result = await service.synchronize()

        let items = try await repository.items()
        XCTAssertEqual(result.importedCount, 1)
        XCTAssertEqual(result.failures.map(\.relativePath), ["Broken"])
        XCTAssertEqual(items.map(\.originalFileName), ["Good.cbz"])
    }

    func testConcurrentSyncRequestsShareOneScan() async throws {
        let root = try makeTemporaryRoot()
        let scanner = CountingManagedLibraryScanner(delay: 0.1)
        let (service, _) = try makeService(rootURL: root, scanner: scanner)

        async let first = service.synchronize()
        async let second = service.synchronize()
        let results = await [first, second]

        XCTAssertEqual(results[0], results[1])
        XCTAssertEqual(scanner.scanCount, 1)
    }

    func testManagedRenameKeepsBookAndRemovalIgnoresOnlyTheLibraryRecord() async throws {
        let root = try makeTemporaryRoot()
        let old = root.appendingPathComponent("Book.cbz")
        let new = root.appendingPathComponent("Renamed.cbz")
        try writeTestCBZ(to: old)
        let (service, repository) = try makeService(rootURL: root, bookmarkCoder: BookmarkCoderStub(resolvedURL: new))
        _ = await service.synchronize()
        let initial = try await repository.items()
        let original = try XCTUnwrap(initial.first)
        try await repository.rename(itemID: original.id, displayName: "Memo")
        try FileManager.default.moveItem(at: old, to: new)
        _ = await service.synchronize()
        let books = try await repository.items()
        XCTAssertEqual(books.map(\.id), [original.id])
        XCTAssertEqual(books.first?.originalFileName, "Renamed.cbz")
        XCTAssertEqual(books.first?.displayName, "Memo")
        XCTAssertEqual(books.first?.status, .available)
        try await repository.remove(itemIDs: [original.id])
        _ = await service.synchronize()
        let remaining = try await repository.items()
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
    }

    private func makeService(
        rootURL: URL,
        scanner: any ManagedLibraryScanning = ManagedLibraryScanner(),
        bookmarkCoder: any BookmarkCoding = BookmarkCoderStub()
    ) throws -> (ManagedLibrarySyncService, GRDBShelfRepository) {
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        return (
            ManagedLibrarySyncService(
                rootURL: rootURL,
                scanner: scanner,
                repository: repository,
                fileImportService: FileImportService(
                    repository: repository,
                    bookmarkCoder: bookmarkCoder
                ),
                directoryImportService: DirectoryImportService(
                    repository: repository,
                    bookmarkCoder: bookmarkCoder
                )
            ),
            repository
        )
    }

    private func makeTemporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func writeTestCBZ(
        to url: URL,
        entryPath: String = "001.png"
    ) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let archive = try Archive(url: url, accessMode: .create)
        let data = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52
        ])
        try archive.addEntry(
            with: entryPath,
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: .deflate,
            provider: { position, size in
                let lower = Int(position)
                let upper = min(lower + size, data.count)
                return data.subdata(in: lower..<upper)
            }
        )
    }
}

private final class CountingManagedLibraryScanner: ManagedLibraryScanning, @unchecked Sendable {
    private let lock = NSLock()
    private let delay: TimeInterval
    private var storedScanCount = 0

    init(delay: TimeInterval) {
        self.delay = delay
    }

    var scanCount: Int {
        lock.withLock { storedScanCount }
    }

    func scan(rootURL: URL) throws -> [ManagedLibraryCandidate] {
        lock.withLock { storedScanCount += 1 }
        Thread.sleep(forTimeInterval: delay)
        return []
    }
}

private struct FixedManagedLibraryScanner: ManagedLibraryScanning {
    let candidates: [ManagedLibraryCandidate]

    func scan(rootURL: URL) throws -> [ManagedLibraryCandidate] {
        candidates
    }
}
