import XCTest
@testable import LocalReader

final class FileImportServiceTests: XCTestCase {
    func testAddToShelfPersistsSinglePageManifestForImage() async throws {
        let repository = ShelfRepositorySpy()
        let service = FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let imageURL = root.appendingPathComponent("Cover.png")
        try writeTestPNG(to: imageURL)

        _ = try await service.open(url: imageURL, mode: .addToShelf)

        let importedContents = await repository.importedContents
        let imported = try XCTUnwrap(importedContents.first)
        let manifest = try XCTUnwrap(imported.manifest)
        XCTAssertEqual(imported.item.sourceKind, .localFile)
        XCTAssertEqual(imported.item.readerKind, .imagePages)
        XCTAssertEqual(imported.item.manifestRevision, 1)
        XCTAssertEqual(imported.item.indexStatus, .ready)
        XCTAssertEqual(manifest.revision, 1)
        XCTAssertEqual(manifest.pages.count, 1)
        XCTAssertEqual(manifest.pages.first?.relativePath, "Cover.png")
        XCTAssertEqual(manifest.pages.first?.sourceLocator, "Cover.png")
        XCTAssertEqual(manifest.pages.first?.mediaType, .png)
    }

    func testManagedFilePersistsRelativePathWithoutChangingSource() async throws {
        let repository = ShelfRepositorySpy()
        let service = FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let fileURL = try fixtureURL("Book.cbz")
        let originalData = try Data(contentsOf: fileURL)

        let result = try await service.importManagedFile(
            url: fileURL,
            relativePath: try ManagedRelativePath("Book.cbz")
        )

        let importedContents = await repository.importedContents
        let imported = try XCTUnwrap(importedContents.first)
        XCTAssertEqual(result.openedFile.format, .cbz)
        XCTAssertEqual(result.shelfItem?.sourceKind, .archive)
        XCTAssertEqual(imported.source.managedRelativePath, "Book.cbz")
        XCTAssertEqual(try Data(contentsOf: fileURL), originalData)
    }

    func testTemporaryArchiveCanBeReadWithoutPersistingAnyShelfRecords() async throws {
        let repository = ShelfRepositorySpy()
        let importer = FileImportService(repository: repository, bookmarkCoder: BookmarkCoderStub())
        let url = try fixtureURL("sample.cbz")
        let session = try await importer.temporarySession(url: url)
        XCTAssertTrue(session.isTemporary)
        XCTAssertEqual(session.content.imageManifest?.pages.first?.relativePath, "001.png")
        XCTAssertEqual(session.sourceURL, url)
        let records = await repository.importedContents
        XCTAssertTrue(records.isEmpty)
    }

    func testTemporaryOpenDoesNotPersist() async throws {
        let repository = ShelfRepositorySpy()
        let service = FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )

        let result = try await service.open(
            url: try fixtureURL("sample.cbz"),
            mode: .temporary
        )

        XCTAssertNotNil(result.openedFile)
        let saved = await repository.savedItems
        XCTAssertTrue(saved.isEmpty)
    }

    func testAddToShelfPersistsOriginalAndDisplayNames() async throws {
        let repository = ShelfRepositorySpy()
        let service = FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )

        _ = try await service.open(
            url: try fixtureURL("sample.cbz"),
            mode: .addToShelf
        )

        let saved = await repository.savedItems
        XCTAssertEqual(saved.first?.originalFileName, "sample.cbz")
        XCTAssertEqual(saved.first?.displayName, "sample")
        XCTAssertNil(saved.first?.lastOpenedAt)
    }

    func testAddToShelfPersistsUnifiedArchiveSource() async throws {
        let repository = ShelfRepositorySpy()
        let service = FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )

        let result = try await service.open(
            url: try fixtureURL("sample.cbz"),
            mode: .addToShelf
        )

        let importedContents = await repository.importedContents
        let imported = try XCTUnwrap(importedContents.first)
        XCTAssertEqual(importedContents.count, 1)
        XCTAssertEqual(result.shelfItem?.sourceKind, .archive)
        XCTAssertEqual(imported.item.sourceKind, .archive)
        XCTAssertEqual(imported.source.kind, .archive)
        XCTAssertEqual(imported.item.activeSourceID, imported.source.id)
        XCTAssertEqual(result.shelfItem?.activeSourceID, imported.source.id)
        XCTAssertEqual(imported.source.archiveAccessMode, .direct)
    }

    func testAddToShelfPersistsReadyManifestForCBZ() async throws {
        let repository = ShelfRepositorySpy()
        let service = FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("Chapter 2/002.png", Data([0x89, 0x50, 0x4E, 0x47])),
            ("Chapter 1/001.jpg", Data([0xFF, 0xD8, 0xFF]))
        ])

        let result = try await service.open(url: archiveURL, mode: .addToShelf)

        let importedContents = await repository.importedContents
        let imported = try XCTUnwrap(importedContents.first)
        let manifest = try XCTUnwrap(imported.manifest)
        XCTAssertEqual(result.shelfItem?.readerKind, .imagePages)
        XCTAssertEqual(result.shelfItem?.indexStatus, .ready)
        XCTAssertEqual(result.shelfItem?.manifestRevision, 1)
        XCTAssertEqual(manifest.pages.map(\.relativePath), [
            "Chapter 1/001.jpg",
            "Chapter 2/002.png"
        ])
    }

    func testCorruptCBZDoesNotPersistPartialShelfContent() async throws {
        let repository = ShelfRepositorySpy()
        let service = FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let archiveURL = try fixtureURL("broken.cbz")

        do {
            _ = try await service.open(url: archiveURL, mode: .addToShelf)
            XCTFail("Expected import to fail")
        } catch {
            // Expected: a corrupt archive must be rejected before persistence.
        }
        let importedContents = await repository.importedContents
        XCTAssertTrue(importedContents.isEmpty)
    }
}
