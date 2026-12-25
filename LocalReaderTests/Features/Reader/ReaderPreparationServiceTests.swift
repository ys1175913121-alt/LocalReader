import Foundation
import XCTest
@testable import LocalReader

final class ReaderPreparationServiceTests: XCTestCase {
    func testPrepareReturnsQuickLookSessionForWordDocument() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let docxURL = dir.appendingPathComponent("Report.docx")
        try Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00]).write(to: docxURL)

        let itemID = UUID()
        let sourceID = UUID()
        let item = ShelfItem(
            id: itemID,
            bookmarkData: Data("bookmark".utf8),
            originalFileName: "Report.docx",
            displayName: "Report",
            fileFingerprint: "word-docx",
            format: .docx,
            sourceKind: .localFile,
            readerKind: .quickLook,
            activeSourceID: sourceID,
            manifestRevision: 0,
            indexStatus: .idle,
            status: .available,
            createdAt: .now
        )
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: .localFile,
            bookmarkData: Data("bookmark".utf8),
            secretReference: nil,
            displayLocation: "Report.docx",
            managedRelativePath: nil,
            relativeOutputPath: nil,
            archiveAccessMode: nil,
            availability: .available,
            createdAt: .now,
            updatedAt: .now
        )
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: ImportedShelfContent(item: item, source: source, manifest: nil))
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub(url: docxURL)
        )

        let session = try await service.prepare(itemID: itemID)
        XCTAssertTrue(session.content.isQuickLook)
        XCTAssertEqual(session.sourceURL, docxURL)
        XCTAssertEqual(session.initialPageIndex, 0)
    }

    func testPrepareSynthesizesManifestForLegacySingleImage() async throws {
        let itemID = UUID()
        let sourceID = UUID()
        let item = ShelfItem(
            id: itemID,
            bookmarkData: Data("bookmark".utf8),
            originalFileName: "Cover.jpg",
            displayName: "Cover",
            fileFingerprint: "legacy-image",
            format: .jpeg,
            sourceKind: .localFile,
            readerKind: .imagePages,
            activeSourceID: sourceID,
            manifestRevision: 0,
            indexStatus: .idle,
            status: .available,
            createdAt: .now
        )
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: .localFile,
            bookmarkData: Data("bookmark".utf8),
            secretReference: nil,
            displayLocation: "Cover.jpg",
            managedRelativePath: nil,
            relativeOutputPath: nil,
            archiveAccessMode: nil,
            availability: .available,
            createdAt: .now,
            updatedAt: .now
        )
        let repository = ShelfRepositorySpy()
        await repository.save(
            importedContent: ImportedShelfContent(
                item: item,
                source: source,
                manifest: nil
            )
        )
        let imageURL = URL(fileURLWithPath: "/tmp/Cover.jpg")
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub(url: imageURL)
        )

        let session = try await service.prepare(itemID: itemID)

        XCTAssertEqual(session.sourceURL, imageURL)
        XCTAssertEqual(session.manifest.revision, 1)
        XCTAssertEqual(session.manifest.sourceFingerprint, "legacy-image")
        XCTAssertEqual(session.manifest.pages.count, 1)
        XCTAssertEqual(session.manifest.pages.first?.relativePath, "Cover.jpg")
        XCTAssertEqual(session.manifest.pages.first?.sourceLocator, "Cover.jpg")
        XCTAssertEqual(session.manifest.pages.first?.mediaType, .jpeg)
    }

    func testResumeClampsToShorterManifestAndAcceptsExplicitRestart() async throws {
        let content = makeContent(pageCount: 2)
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let progress = try XCTUnwrap(ReadingProgress(pageIndex: 9, pageCount: 12))
        await repository.recordReading(itemID: content.item.id, progress: progress, at: .now)
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub(url: URL(fileURLWithPath: "/tmp/Album"))
        )
        let resumed = try await service.prepare(itemID: content.item.id)
        let restarted = try await service.prepare(itemID: content.item.id, initialPageIndex: 0)
        XCTAssertEqual(resumed.initialPageIndex, 1)
        XCTAssertEqual(restarted.initialPageIndex, 0)
    }

    func testPrepareReturnsActiveImageDirectorySession() async throws {
        let content = makeContent(pageCount: 2)
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let sourceURL = URL(fileURLWithPath: "/tmp/Album", isDirectory: true)
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub(url: sourceURL)
        )

        let session = try await service.prepare(
            itemID: content.item.id,
            initialPageIndex: 1
        )

        XCTAssertEqual(session.item, content.item)
        XCTAssertEqual(session.source, content.source)
        XCTAssertEqual(session.manifest, content.manifest)
        XCTAssertEqual(session.sourceURL, sourceURL)
        XCTAssertEqual(session.initialPageIndex, 1)
    }

    func testPrepareUsesImageDirectorySourceWhenLegacyReaderKindIsNotUpdated() async throws {
        let content = makeContent(readerKind: .quickLook, pageCount: 2)
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub()
        )

        let session = try await service.prepare(itemID: content.item.id)

        XCTAssertEqual(session.manifest.pages.count, 2)
        XCTAssertEqual(session.source.kind, .imageDirectory)
    }

    func testPrepareRejectsMissingActiveSource() async throws {
        let item = ShelfItem.fixture(
            id: UUID(),
            sourceKind: .imageDirectory,
            readerKind: .imagePages,
            activeSourceID: UUID(),
            manifestRevision: 1,
            indexStatus: .ready
        )
        let repository = ShelfRepositorySpy(items: [item])
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub()
        )

        await assertPreparationError(.sourceNotFound) {
            try await service.prepare(itemID: item.id)
        }
    }

    func testPrepareRejectsMissingManifest() async throws {
        let content = makeContent(pageCount: nil)
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub()
        )

        await assertPreparationError(.manifestNotFound) {
            try await service.prepare(itemID: content.item.id)
        }
    }

    func testPrepareRejectsEmptyManifest() async throws {
        let content = makeContent(pageCount: 0)
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub()
        )

        await assertPreparationError(.emptyManifest) {
            try await service.prepare(itemID: content.item.id)
        }
    }

    func testPrepareRejectsManifestOwnedByAnotherSource() async throws {
        let content = makeContent(pageCount: 1)
        let wrongSourceID = UUID()
        let invalidManifest = PageManifest(
            shelfItemID: content.item.id,
            sourceID: wrongSourceID,
            revision: 1,
            sourceFingerprint: "wrong-owner",
            pages: [makePage(
                itemID: content.item.id,
                sourceID: wrongSourceID,
                index: 0
            )],
            skippedCount: 0,
            generatedAt: .now
        )
        let repository = ShelfRepositorySpy()
        await repository.save(
            importedContent: ImportedShelfContent(
                item: content.item,
                source: content.source,
                manifest: invalidManifest
            )
        )
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub()
        )

        await assertPreparationError(.manifestOwnershipMismatch) {
            try await service.prepare(itemID: content.item.id)
        }
    }

    func testPrepareRejectsUnavailableSource() async throws {
        var content = makeContent(pageCount: 1)
        content = ImportedShelfContent(
            item: content.item,
            source: withAvailability(content.source, .unavailable),
            manifest: content.manifest
        )
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub()
        )

        await assertPreparationError(.sourceUnavailable) {
            try await service.prepare(itemID: content.item.id)
        }
    }

    func testPrepareReturnsArchiveSession() async throws {
        let content = makeContent(
            sourceKind: .archive,
            format: .cbz,
            pageCount: 1
        )
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub()
        )

        let session = try await service.prepare(itemID: content.item.id)
        XCTAssertEqual(session.source.kind, SourceKind.archive)
        XCTAssertEqual(session.manifest.pages.count, 1)
    }

    func testPrepareReturnsPDFSessionWithoutImageManifest() async throws {
        let content = makeContent(
            sourceKind: .localFile,
            readerKind: .pdf,
            format: .pdf,
            pageCount: nil
        )
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let sourceURL = URL(fileURLWithPath: "/tmp/LocalReader-\(UUID().uuidString).pdf")
        try Data("pdf fixture".utf8).write(to: sourceURL)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: sourceURL)
        }
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub(url: sourceURL)
        )

        let session = try await service.prepare(itemID: content.item.id)

        XCTAssertEqual(session.item.readerKind, .pdf)
        XCTAssertEqual(session.content, .pdf)
        XCTAssertEqual(session.sourceURL, sourceURL)
    }

    func testPrepareRejectsMissingPDFFile() async throws {
        let content = makeContent(
            sourceKind: .localFile,
            readerKind: .pdf,
            format: .pdf,
            pageCount: nil
        )
        let repository = ShelfRepositorySpy()
        await repository.save(importedContent: content)
        let missingURL = URL(
            fileURLWithPath: "/tmp/LocalReader-missing-\(UUID().uuidString).pdf"
        )
        let service = ReaderPreparationService(
            repository: repository,
            bookmarkCoder: ReaderBookmarkCoderStub(url: missingURL)
        )

        await assertPreparationError(.sourceUnavailable) {
            try await service.prepare(itemID: content.item.id)
        }
    }
}

private extension ReaderPreparationServiceTests {
    func assertPreparationError(
        _ expected: ReaderPreparationError,
        operation: () async throws -> ReaderSession
    ) async {
        do {
            _ = try await operation()
            XCTFail("Expected preparation to fail with \(expected)")
        } catch {
            XCTAssertEqual(error as? ReaderPreparationError, expected)
        }
    }

    func makeContent(
        sourceKind: SourceKind = .imageDirectory,
        readerKind: ReaderKind = .imagePages,
        format: FileFormat = .unknown,
        pageCount: Int? = 1,
        manifest: PageManifest? = nil
    ) -> ImportedShelfContent {
        let itemID = UUID()
        let sourceID = UUID()
        let item = ShelfItem.fixture(
            id: itemID,
            originalFileName: "Album",
            format: format,
            sourceKind: sourceKind,
            readerKind: readerKind,
            activeSourceID: sourceID,
            manifestRevision: 1,
            indexStatus: .ready
        )
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: sourceKind,
            bookmarkData: Data("bookmark".utf8),
            secretReference: nil,
            displayLocation: "Album",
            managedRelativePath: nil,
            relativeOutputPath: nil,
            archiveAccessMode: nil,
            availability: .available,
            createdAt: .now,
            updatedAt: .now
        )
        let generatedManifest: PageManifest?
        if let manifest {
            generatedManifest = manifest
        } else if let pageCount {
            generatedManifest = PageManifest(
                shelfItemID: itemID,
                sourceID: sourceID,
                revision: 1,
                sourceFingerprint: "fixture",
                pages: (0..<pageCount).map {
                    makePage(itemID: itemID, sourceID: sourceID, index: $0)
                },
                skippedCount: 0,
                generatedAt: .now
            )
        } else {
            generatedManifest = nil
        }
        return ImportedShelfContent(
            item: item,
            source: source,
            manifest: generatedManifest
        )
    }

    func makePage(itemID: UUID, sourceID: UUID, index: Int) -> PageRecord {
        PageRecord(
            id: "page-\(index)",
            shelfItemID: itemID,
            sourceID: sourceID,
            pageIndex: index,
            relativePath: "\(index + 1).png",
            chapterPath: nil,
            mediaType: .png,
            byteCount: 10,
            pixelWidth: nil,
            pixelHeight: nil,
            sourceLocator: "\(index + 1).png",
            modifiedAt: nil,
            checksum: nil
        )
    }

    func withAvailability(
        _ source: ContentSource,
        _ availability: SourceAvailability
    ) -> ContentSource {
        var source = source
        source.availability = availability
        return source
    }
}

private struct ReaderBookmarkCoderStub: BookmarkCoding {
    var url = URL(fileURLWithPath: "/tmp/Album", isDirectory: true)

    func encode(url: URL) throws -> Data {
        Data(url.path.utf8)
    }

    func resolve(data: Data) throws -> (url: URL, isStale: Bool) {
        (url, false)
    }
}
