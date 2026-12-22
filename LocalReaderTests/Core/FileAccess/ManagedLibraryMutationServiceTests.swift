import GRDB
import XCTest
import ZIPFoundation
@testable import LocalReader

final class ManagedLibraryMutationServiceTests: XCTestCase {
    func testPhysicalRenameDoesNotDiscardBookAlias() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Series/Book.cbz")
        var edited = fixture.item
        edited.rename(to: "通勤读物")
        try await fixture.repository.save(item: edited)
        let result = try await fixture.service.rename(item: edited, to: "Another")
        XCTAssertEqual(result.originalFileName, "Another.cbz")
        XCTAssertEqual(result.displayName, "通勤读物")
        let stored = try await fixture.repository.item(id: edited.id)
        XCTAssertEqual(stored?.displayName, "通勤读物")
    }

    func testRenameManagedFileChangesDiskNameAndRepositoryPath() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Series/Book.cbz")
        let originalItemID = fixture.item.id
        let originalSourceID = try XCTUnwrap(fixture.item.activeSourceID)

        let renamed = try await fixture.service.rename(
            item: fixture.item,
            to: "Renamed"
        )

        let destination = fixture.root.appendingPathComponent("Series/Renamed.cbz")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(renamed.id, originalItemID)
        XCTAssertEqual(renamed.activeSourceID, originalSourceID)
        XCTAssertEqual(renamed.originalFileName, "Renamed.cbz")
        XCTAssertEqual(renamed.displayName, "Renamed")
        let savedItem = try await fixture.repository.item(id: originalItemID)
        let savedSource = try await fixture.repository.source(id: originalSourceID)
        XCTAssertEqual(savedItem?.id, renamed.id)
        XCTAssertEqual(savedItem?.activeSourceID, renamed.activeSourceID)
        XCTAssertEqual(savedItem?.originalFileName, renamed.originalFileName)
        XCTAssertEqual(savedItem?.displayName, renamed.displayName)
        XCTAssertEqual(savedItem?.bookmarkData, renamed.bookmarkData)
        XCTAssertEqual(savedItem?.fileFingerprint, renamed.fileFingerprint)
        XCTAssertEqual(savedSource?.managedRelativePath, "Series/Renamed.cbz")
        XCTAssertEqual(savedSource?.displayLocation, "Series/Renamed.cbz")
        XCTAssertEqual(savedSource?.bookmarkData, Data(destination.path.utf8))
    }

    func testMoveManagedFileCreatesDestinationDirectoryAndPreservesShelfIdentity() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Incoming/Book.cbz")
        var customized = fixture.item
        customized.rename(to: "自定义名称")
        try await fixture.repository.save(item: customized)
        let sourceID = try XCTUnwrap(customized.activeSourceID)

        let moved = try await fixture.service.move(
            item: customized,
            toRelativeDirectory: "Library/2026"
        )

        let destination = fixture.root.appendingPathComponent("Library/2026/Book.cbz")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(moved.id, customized.id)
        XCTAssertEqual(moved.activeSourceID, sourceID)
        XCTAssertEqual(moved.displayName, "自定义名称")
        let savedSource = try await fixture.repository.source(id: sourceID)
        XCTAssertEqual(savedSource?.managedRelativePath, "Library/2026/Book.cbz")
        XCTAssertEqual(savedSource?.displayLocation, "Library/2026/Book.cbz")
    }

    func testRenameRejectsEmptyTraversalExtensionChangeAndExistingDestinationWithoutChangingSource() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Series/Book.cbz")
        try writeTestCBZ(to: fixture.root.appendingPathComponent("Series/Existing.cbz"))

        for invalidName in ["", "../Other", ".hidden", "Other.pdf", "Existing.cbz"] {
            do {
                _ = try await fixture.service.rename(item: fixture.item, to: invalidName)
                XCTFail("Expected \(invalidName) to be rejected")
            } catch {}
            XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
        }

        let sourceID = try XCTUnwrap(fixture.item.activeSourceID)
        let savedItem = try await fixture.repository.item(id: fixture.item.id)
        let savedSource = try await fixture.repository.source(id: sourceID)
        XCTAssertEqual(savedItem?.id, fixture.item.id)
        XCTAssertEqual(savedItem?.activeSourceID, fixture.item.activeSourceID)
        XCTAssertEqual(savedItem?.originalFileName, fixture.item.originalFileName)
        XCTAssertEqual(savedItem?.displayName, fixture.item.displayName)
        XCTAssertEqual(savedItem?.bookmarkData, fixture.item.bookmarkData)
        XCTAssertEqual(savedItem?.fileFingerprint, fixture.item.fileFingerprint)
        XCTAssertEqual(savedSource?.managedRelativePath, "Series/Book.cbz")
    }

    func testRenameRollsBackDiskMoveWhenRepositorySaveFails() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Series/Book.cbz")
        try await fixture.repository.database.writer.write { db in
            try db.execute(sql: """
                CREATE TRIGGER rejectManagedMutation
                BEFORE UPDATE OF originalFileName ON shelfItem
                WHEN OLD.id = '\(fixture.item.id.uuidString.lowercased())'
                BEGIN SELECT RAISE(ABORT, 'managed mutation rejected'); END
                """)
        }
        let destination = fixture.root.appendingPathComponent("Series/Renamed.cbz")

        do {
            _ = try await fixture.service.rename(item: fixture.item, to: "Renamed")
            XCTFail("Expected repository save to fail")
        } catch {}

        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        let sourceID = try XCTUnwrap(fixture.item.activeSourceID)
        let savedItem = try await fixture.repository.item(id: fixture.item.id)
        let savedSource = try await fixture.repository.source(id: sourceID)
        XCTAssertEqual(savedItem?.originalFileName, "Book.cbz")
        XCTAssertEqual(savedItem?.displayName, "Book")
        XCTAssertEqual(savedSource?.managedRelativePath, "Series/Book.cbz")
    }

    func testMoveRemovesNewDestinationDirectoriesWhenRepositorySaveFails() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Incoming/Book.cbz")
        try await fixture.repository.database.writer.write { db in
            try db.execute(sql: """
                CREATE TRIGGER rejectManagedMove
                BEFORE UPDATE OF originalFileName ON shelfItem
                WHEN OLD.id = '\(fixture.item.id.uuidString.lowercased())'
                BEGIN SELECT RAISE(ABORT, 'managed move rejected'); END
                """)
        }
        let destinationDirectory = fixture.root
            .appendingPathComponent("Library/2026", isDirectory: true)
        let destination = destinationDirectory.appendingPathComponent("Book.cbz")

        do {
            _ = try await fixture.service.move(
                item: fixture.item,
                toRelativeDirectory: "Library/2026"
            )
            XCTFail("Expected repository save to fail")
        } catch {}

        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destinationDirectory.path))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent("Library").path
            )
        )
    }

    func testRenameReportsWhenDiskRollbackAlsoFails() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Series/Book.cbz")
        let service = ManagedLibraryMutationService(
            rootURL: fixture.root,
            repository: fixture.repository,
            bookmarkCoder: RollbackBlockingBookmarkCoder(
                originalURL: fixture.sourceURL
            )
        )
        let destination = fixture.root.appendingPathComponent("Series/Renamed.cbz")

        do {
            _ = try await service.rename(item: fixture.item, to: "Renamed")
            XCTFail("Expected rollback failure to be reported")
        } catch let error as ManagedLibraryMutationError {
            XCTAssertEqual(error, .rollbackFailed)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
    }

    func testRenameRejectsSourceReachedThroughSymlinkDirectory() async throws {
        let root = try makeTemporaryDirectory()
        let externalRoot = try makeTemporaryDirectory()
        let externalFile = externalRoot.appendingPathComponent("Book.cbz")
        try writeTestCBZ(to: externalFile)
        let linkedDirectory = root.appendingPathComponent("Escape", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            at: linkedDirectory,
            withDestinationURL: externalRoot
        )
        let linkedFile = linkedDirectory.appendingPathComponent("Book.cbz")
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let bookmarkCoder = BookmarkCoderStub()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: bookmarkCoder
        ).importManagedFile(
            url: linkedFile,
            relativePath: try ManagedRelativePath("Escape/Book.cbz")
        )
        let item = try XCTUnwrap(result.shelfItem)
        let service = ManagedLibraryMutationService(
            rootURL: root,
            repository: repository,
            bookmarkCoder: bookmarkCoder
        )

        do {
            _ = try await service.rename(item: item, to: "Renamed")
            XCTFail("Expected a source outside the managed root to be rejected")
        } catch let error as ManagedLibraryMutationError {
            XCTAssertEqual(error, .sourceOutsideManagedRoot)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: externalFile.path))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: externalRoot.appendingPathComponent("Renamed.cbz").path
            )
        )
    }

    func testMoveRejectsDestinationReachedThroughSymlinkDirectory() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Incoming/Book.cbz")
        let externalRoot = try makeTemporaryDirectory()
        let linkedDirectory = fixture.root.appendingPathComponent("Escape", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            at: linkedDirectory,
            withDestinationURL: externalRoot
        )

        do {
            _ = try await fixture.service.move(
                item: fixture.item,
                toRelativeDirectory: "Escape"
            )
            XCTFail("Expected a destination outside the managed root to be rejected")
        } catch let error as ManagedLibraryMutationError {
            XCTAssertEqual(error, .invalidDestination)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: externalRoot.appendingPathComponent("Book.cbz").path
            )
        )
    }

    func testMoveRejectsHiddenDestinationWithoutChangingSource() async throws {
        let fixture = try await makeManagedFileFixture(relativePath: "Incoming/Book.cbz")

        do {
            _ = try await fixture.service.move(
                item: fixture.item,
                toRelativeDirectory: "Library/.Hidden"
            )
            XCTFail("Expected a hidden destination to be rejected")
        } catch let error as ManagedLibraryMutationError {
            XCTAssertEqual(error, .invalidDestination)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.sourceURL.path))
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent("Library/.Hidden/Book.cbz").path
            )
        )
    }

    func testMutationRejectsExternalOrDirectorySourceWhenFileMutationIsRequested() async throws {
        let root = try makeTemporaryDirectory()
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let bookmarkCoder = BookmarkCoderStub()
        let service = ManagedLibraryMutationService(
            rootURL: root,
            repository: repository,
            bookmarkCoder: bookmarkCoder
        )
        let externalURL = root.appendingPathComponent("External.cbz")
        try writeTestCBZ(to: externalURL)
        let external = try await FileImportService(
            repository: repository,
            bookmarkCoder: bookmarkCoder
        ).open(url: externalURL, mode: .addToShelf).shelfItem
        let externalItem = try XCTUnwrap(external)

        do {
            _ = try await service.rename(item: externalItem, to: "Changed")
            XCTFail("Expected external source to be rejected")
        } catch {}

        let albumURL = root.appendingPathComponent("Album")
        try writeTestPNG(to: albumURL.appendingPathComponent("1.png"))
        let directoryItem = try await DirectoryImportService(
            repository: repository,
            bookmarkCoder: bookmarkCoder
        ).importManagedDirectory(
            url: albumURL,
            relativePath: try ManagedRelativePath("Album")
        ).item
        do {
            _ = try await service.move(
                item: directoryItem,
                toRelativeDirectory: "Moved"
            )
            XCTFail("Expected directory source to be rejected")
        } catch {}

        XCTAssertTrue(FileManager.default.fileExists(atPath: externalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: albumURL.path))
    }

    func testRenameManagedSingleImageUpdatesManifestLocator() async throws {
        let fixture = try await makeManagedFileFixture(
            relativePath: "Images/Cover.png",
            write: { try writeTestPNG(to: $0) }
        )

        let renamed = try await fixture.service.rename(item: fixture.item, to: "Front")

        let savedManifest = try await fixture.repository.manifest(shelfItemID: renamed.id)
        let manifest = try XCTUnwrap(savedManifest)
        XCTAssertEqual(manifest.pages.map(\.relativePath), ["Front.png"])
        XCTAssertEqual(manifest.pages.map(\.sourceLocator), ["Front.png"])
        XCTAssertEqual(manifest.sourceFingerprint, renamed.fileFingerprint)
    }
}

private struct ManagedFileFixture {
    let root: URL
    let sourceURL: URL
    let repository: GRDBShelfRepository
    let service: ManagedLibraryMutationService
    let item: ShelfItem
}

private func makeManagedFileFixture(
    relativePath: String,
    write: (URL) throws -> Void = writeTestCBZ
) async throws -> ManagedFileFixture {
    let root = try makeTemporaryDirectory()
    let sourceURL = root.appendingPathComponent(relativePath)
    try FileManager.default.createDirectory(
        at: sourceURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try write(sourceURL)
    let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
    let bookmarkCoder = BookmarkCoderStub()
    let result = try await FileImportService(
        repository: repository,
        bookmarkCoder: bookmarkCoder
    ).importManagedFile(
        url: sourceURL,
        relativePath: try ManagedRelativePath(relativePath)
    )
    return ManagedFileFixture(
        root: root,
        sourceURL: sourceURL,
        repository: repository,
        service: ManagedLibraryMutationService(
            rootURL: root,
            repository: repository,
            bookmarkCoder: bookmarkCoder
        ),
        item: try XCTUnwrap(result.shelfItem)
    )
}

private func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func writeTestCBZ(to url: URL) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let archive = try Archive(url: url, accessMode: .create)
    let data = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52
    ])
    try archive.addEntry(
        with: "001.png",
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

private struct RollbackBlockingBookmarkCoder: BookmarkCoding {
    let originalURL: URL

    func encode(url: URL) throws -> Data {
        try Data([0]).write(to: originalURL)
        throw CocoaError(.fileWriteUnknown)
    }

    func resolve(data: Data) throws -> (url: URL, isStale: Bool) {
        (originalURL, false)
    }
}
