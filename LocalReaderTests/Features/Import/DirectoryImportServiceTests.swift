import Foundation
import XCTest
@testable import LocalReader

final class DirectoryImportServiceTests: XCTestCase {
    func testManagedDirectoryPersistsRelativePath() async throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("1.png"))
        let repository = ShelfRepositorySpy()
        let service = DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )

        let result = try await service.importManagedDirectory(
            url: root,
            relativePath: try ManagedRelativePath("Album")
        )

        XCTAssertEqual(result.source.managedRelativePath, "Album")
        XCTAssertEqual(result.manifest.pages.map(\.relativePath), ["1.png"])
    }

    func testRefreshingManagedDirectoryPreservesMetadataAndUpdatesManifest() async throws {
        let root = try makeTemporaryDirectory()
        let firstImage = root.appendingPathComponent("1.png")
        try writeTestPNG(to: firstImage)
        let originalData = try Data(contentsOf: firstImage)
        let repository = ShelfRepositorySpy()
        let service = DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let imported = try await service.importManagedDirectory(
            url: root,
            relativePath: try ManagedRelativePath("Album")
        )
        let folder = ShelfFolder(name: "收藏", sortOrder: 0)
        var customized = imported.item
        customized.rename(to: "自定义名称")
        customized.move(to: folder.id)
        customized.lastOpenedAt = Date(timeIntervalSince1970: 123)
        var unavailableSource = imported.source
        unavailableSource.availability = .unavailable
        try writeTestPNG(to: root.appendingPathComponent("2.png"), color: .white)

        let refreshed = try await service.refreshManagedDirectory(
            item: customized,
            source: unavailableSource,
            url: root
        )

        XCTAssertEqual(refreshed.item.id, imported.item.id)
        XCTAssertEqual(refreshed.source.id, imported.source.id)
        XCTAssertEqual(refreshed.item.displayName, "自定义名称")
        XCTAssertEqual(refreshed.item.folderID, folder.id)
        XCTAssertEqual(refreshed.item.createdAt, imported.item.createdAt)
        XCTAssertEqual(refreshed.item.lastOpenedAt, customized.lastOpenedAt)
        XCTAssertEqual(refreshed.item.manifestRevision, imported.item.manifestRevision + 1)
        XCTAssertEqual(refreshed.manifest.revision, imported.manifest.revision + 1)
        XCTAssertEqual(refreshed.manifest.pages.count, 2)
        XCTAssertEqual(refreshed.source.availability, .available)
        XCTAssertEqual(try Data(contentsOf: firstImage), originalData)
    }

    func testRefreshingUnchangedManagedDirectoryDoesNotCreateDuplicate() async throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("1.png"))
        let repository = ShelfRepositorySpy()
        let service = DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let imported = try await service.importManagedDirectory(
            url: root,
            relativePath: try ManagedRelativePath("Album")
        )

        let refreshed = try await service.refreshManagedDirectory(
            item: imported.item,
            source: imported.source,
            url: root
        )

        XCTAssertEqual(refreshed.item.id, imported.item.id)
        XCTAssertEqual(refreshed.source.id, imported.source.id)
        XCTAssertEqual(refreshed.item.manifestRevision, imported.item.manifestRevision)
        XCTAssertEqual(refreshed.manifest.revision, imported.manifest.revision)
        let writes = await repository.importedContents.count
        XCTAssertEqual(writes, 1, "An unchanged directory should not rewrite the page index.")
        let savedItemCount = await repository.savedItems.count
        let savedSourceCount = await repository.savedSources.count
        XCTAssertEqual(savedItemCount, 1)
        XCTAssertEqual(savedSourceCount, 1)
    }

    func testImportPersistsDirectorySourceAndManifestWithoutCopyingImages() async throws {
        let root = try makeTemporaryDirectory()
        let imageURL = root.appendingPathComponent("Chapter 1/1.png")
        try writeTestPNG(to: imageURL)
        let originalData = try Data(contentsOf: imageURL)
        let repository = ShelfRepositorySpy()
        let service = DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )

        let result = try await service.importDirectory(url: root)

        XCTAssertEqual(result.item.sourceKind, .imageDirectory)
        XCTAssertEqual(result.item.readerKind, .imagePages)
        XCTAssertEqual(result.item.displayName, "Chapter 1")
        XCTAssertEqual(result.item.activeSourceID, result.source.id)
        XCTAssertEqual(result.manifest.pages.map(\.relativePath), ["1.png"])
        XCTAssertEqual(result.manifest.pages.first?.sourceLocator, "Chapter 1/1.png")
        XCTAssertEqual(try Data(contentsOf: imageURL), originalData)
        let persisted = await repository.importedContents
        XCTAssertEqual(persisted.count, 1)
        XCTAssertEqual(persisted.first?.manifest, result.manifest)
    }

    func testEmptyDirectoryDoesNotPersistShelfItem() async throws {
        let root = try makeTemporaryDirectory()
        let repository = ShelfRepositorySpy()
        let service = DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )

        do {
            _ = try await service.importDirectory(url: root)
            XCTFail("Expected an empty directory error")
        } catch {
            XCTAssertEqual(error as? DirectoryIndexError, .noImages)
        }

        let persisted = await repository.importedContents
        XCTAssertTrue(persisted.isEmpty)
    }

    func testRebindDirectoryKeepsShelfIdentityAndReplacesManifest() async throws {
        let firstRoot = try makeTemporaryDirectory()
        try writeTestPNG(to: firstRoot.appendingPathComponent("1.png"))
        let secondRoot = try makeTemporaryDirectory()
        try writeTestPNG(to: secondRoot.appendingPathComponent("Chapter 2/10.png"))
        let repository = ShelfRepositorySpy()
        let service = DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let imported = try await service.importDirectory(url: firstRoot)
        var renamed = imported.item
        renamed.rename(to: "My Display Name")

        let rebound = try await service.rebindDirectory(item: renamed, to: secondRoot)

        XCTAssertEqual(rebound.item.id, imported.item.id)
        XCTAssertEqual(rebound.source.id, imported.source.id)
        XCTAssertEqual(rebound.item.displayName, "My Display Name")
        XCTAssertEqual(rebound.item.originalFileName, "Chapter 2")
        XCTAssertEqual(rebound.manifest.pages.map(\.relativePath), ["10.png"])
        XCTAssertEqual(rebound.manifest.revision, 2)
        XCTAssertEqual(rebound.item.manifestRevision, 2)
        let persistedManifest = await repository.manifest(shelfItemID: imported.item.id)
        XCTAssertEqual(persistedManifest, rebound.manifest)
    }

    func testImportBalancesSecurityScopedAccess() async throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("1.png"))
        let manager = DirectoryScopeManagerSpy()
        let service = DirectoryImportService(
            repository: ShelfRepositorySpy(),
            bookmarkCoder: BookmarkCoderStub(),
            securityScope: SecurityScope(manager: manager)
        )

        _ = try await service.importDirectory(url: root)

        XCTAssertEqual(manager.events, [.start, .stop])
    }

    func testCancellingImportCancelsDetachedIndexingWork() async throws {
        let root = try makeTemporaryDirectory()
        let repository = ShelfRepositorySpy()
        let service = DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(),
            indexer: CancellationAwareIndexer()
        )
        let task = Task {
            try await service.importDirectory(url: root)
        }

        try await Task.sleep(for: .milliseconds(20))
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected import cancellation")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
        let persisted = await repository.importedContents
        XCTAssertTrue(persisted.isEmpty)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}

private struct CancellationAwareIndexer: DirectoryIndexing {
    enum TestError: Error {
        case cancellationWasNotForwarded
    }

    func index(rootURL: URL, shelfItemID: UUID, sourceID: UUID) throws -> PageManifest {
        let deadline = Date.now.addingTimeInterval(0.25)
        while Date.now < deadline {
            if Task.isCancelled {
                throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.001)
        }
        throw TestError.cancellationWasNotForwarded
    }
}

private final class DirectoryScopeManagerSpy: SecurityScopeManaging, @unchecked Sendable {
    enum Event: Equatable {
        case start
        case stop
    }

    private let lock = NSLock()
    private var storedEvents: [Event] = []

    var events: [Event] {
        lock.withLock { storedEvents }
    }

    func start(_ url: URL) -> Bool {
        lock.withLock { storedEvents.append(.start) }
        return true
    }

    func stop(_ url: URL) {
        lock.withLock { storedEvents.append(.stop) }
    }
}

extension DirectoryImportServiceTests {
    @MainActor
    func testImportPreservesHierarchyDirectImagesAndNumericOrder() async throws {
        let root = try makeTemporaryDirectory().appendingPathComponent("漫画")
        let urls = ["封面.png", "第10部/1.png", "第2部/第10话/1.png", "第2部/第2话/10.png", "第2部/第2话/2.png"]
        for path in urls { try writeTestPNG(to: root.appendingPathComponent(path)) }
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let importer = DirectoryImportService(repository: repository, bookmarkCoder: SystemBookmarkCoder())
        let books = try await importer.importTree(url: root)
        XCTAssertEqual(books.map(\.item.displayName), ["漫画", "第2话", "第10话", "第10部"])
        XCTAssertEqual(books.map(\.manifest.pages.count), [1, 2, 1, 1])
        XCTAssertEqual(books[1].manifest.pages.map(\.relativePath), ["2.png", "10.png"])
        let reader = ReaderPreparationService(repository: repository, bookmarkCoder: SystemBookmarkCoder())
        for book in books {
            let session = try await reader.prepare(itemID: book.item.id)
            XCTAssertEqual(session.id, book.item.id)
            for page in book.manifest.pages {
                let resolved = try DirectoryPagePathResolver.resolve(rootURL: root, page: page)
                XCTAssertTrue(FileManager.default.fileExists(atPath: resolved.path))
            }
        }
        let store = LibraryStore(repository: repository)
        try await store.load()
        XCTAssertTrue(store.managedPathsByItemID.isEmpty)
        XCTAssertTrue(store.listing.folders.isEmpty)
        XCTAssertEqual(store.listing.books.map(\.id), books.map(\.item.id))
        XCTAssertEqual(store.listing.books.count, 4)
        store.selectedManagedPath = "漫画"
        XCTAssertEqual(store.listing.folders.map(\.name), ["第2部"])
        XCTAssertEqual(Set(store.listing.books.map(\.displayName)), ["漫画", "第10部"])
        store.selectedManagedPath = "漫画/第2部"
        XCTAssertEqual(store.listing.books.map(\.displayName), ["第2话", "第10话"])
        store.selectedManagedPath = nil
        store.searchText = "第2部"
        XCTAssertEqual(store.listing.books.count, 2)
    }

    func testUpgradeFiftyThousandPagesPreservesPositionAndIdentity() async throws {
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let id = UUID(), sourceID = UUID()
        var item = ShelfItem.fixture(id: id, originalFileName: "合辑", sourceKind: .imageDirectory,
                                     readerKind: .imagePages, activeSourceID: sourceID,
                                     manifestRevision: 1, indexStatus: .ready)
        item.rename(to: "我的备注")
        item.readingProgress = ReadingProgress(pageIndex: 43210, pageCount: 50000)
        let source = ContentSource(id: sourceID, shelfItemID: id, kind: .imageDirectory, bookmarkData: Data(),
                                   secretReference: nil, displayLocation: "合辑", managedRelativePath: nil,
                                   relativeOutputPath: nil, archiveAccessMode: nil, availability: .available,
                                   createdAt: .now, updatedAt: .now)
        let pages = (0..<50000).map { i -> PageRecord in
            let chapter = "作品\(i / 500)"
            let path = chapter + "/\(i % 500).jpg"
            return PageRecord(id: String(i), shelfItemID: id, sourceID: sourceID, pageIndex: i,
                              relativePath: path, chapterPath: chapter, mediaType: .jpeg, byteCount: 1,
                              pixelWidth: nil, pixelHeight: nil, sourceLocator: path, modifiedAt: nil, checksum: nil)
        }
        let manifest = PageManifest(shelfItemID: id, sourceID: sourceID, revision: 1, sourceFingerprint: "fixture",
                                    pages: pages, skippedCount: 0, generatedAt: .now)
        try await repository.save(importedContent: ImportedShelfContent(item: item, source: source, manifest: manifest))
        try await repository.splitLegacyDirectories()
        try await repository.splitLegacyDirectories()
        let books = try await repository.items()
        XCTAssertEqual(books.count, 100)
        XCTAssertTrue(books.allSatisfy { $0.totalPages == 500 })
        XCTAssertEqual(books.filter { $0.readingProgress != nil }.count, 1)
        let retained = try XCTUnwrap(books.first { $0.id == id })
        XCTAssertEqual(retained.displayName, "我的备注")
        XCTAssertEqual(retained.directoryPath, "合辑/作品86")
        XCTAssertEqual(retained.readingProgress, ReadingProgress(pageIndex: 210, pageCount: 500))
        let loaded = try await repository.manifest(shelfItemID: id)
        XCTAssertEqual(loaded?.pages[210].sourceLocator, "作品86/210.jpg")
    }
}

extension DirectoryImportServiceTests {
    @MainActor
    func testPickedTreeWithPicturesPDFAndCBZKeepsEveryBookIndependent() async throws {
        let root = try makeTemporaryDirectory().appendingPathComponent("作品集")
        try writeTestPNG(to: root.appendingPathComponent("作品10/3.png"))
        try writeTestPNG(to: root.appendingPathComponent("作品2/第3话/2.png"))
        let fm = FileManager.default
        try fm.copyItem(at: SampleBook.moon.url, to: root.appendingPathComponent("作品2/第12话.pdf"))
        try fm.copyItem(at: SampleBook.night.url, to: root.appendingPathComponent("作品2/第5话.cbz"))
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let coder = SystemBookmarkCoder()
        let service = DirectoryImportService(repository: repository, bookmarkCoder: coder)
        let files = FileImportService(repository: repository, bookmarkCoder: coder)
        let result = try await service.importSelection(url: root, files: files)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(result.books.map(\.item.displayName), ["第3话", "第5话", "第12话", "作品10"])
        let store = LibraryStore(repository: repository)
        try await store.load()
        store.selectedManagedPath = "作品集/作品2"
        XCTAssertEqual(store.listing.books.map(\.displayName), ["第3话", "第5话", "第12话"])
        let reader = ReaderPreparationService(repository: repository, bookmarkCoder: coder)
        for content in result.books {
            let session = try await reader.prepare(itemID: content.item.id)
            XCTAssertEqual(session.id, content.item.id)
        }
        try fm.removeItem(at: root.appendingPathComponent("作品2/第3话"))
        let documentRepository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let documents = DirectoryImportService(repository: documentRepository, bookmarkCoder: coder)
        let onlyFiles = try await documents.importSelection(url: root.appendingPathComponent("作品2"), files: files)
        XCTAssertEqual(onlyFiles.books.count, 2)
    }
}

extension DirectoryImportServiceTests {
    @MainActor
    func testSingleParentSelectionShowsAllNestedBooksWithoutOpeningEachFolder() async throws {
        let root = try makeTemporaryDirectory().appendingPathComponent("合集", isDirectory: true)
        let paths = ["系列10/第1话/1.png", "系列2/第1话/10.png", "系列2/第1话/2.png", "系列2/续篇/第3话/1.png"]
        for path in paths { try writeTestPNG(to: root.appendingPathComponent(path)) }
        try FileManager.default.copyItem(at: SampleBook.moon.url, to: root.appendingPathComponent("系列10/第2话.pdf"))
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let coder = SystemBookmarkCoder()
        let scope = DirectoryScopeManagerSpy()
        let service = DirectoryImportService(repository: repository, bookmarkCoder: coder,
                                             securityScope: SecurityScope(manager: scope))
        let files = FileImportService(repository: repository, bookmarkCoder: coder)
        let selection = ImportSelection([root])
        let result = try await service.importSelection(url: XCTUnwrap(selection.folders.first), files: files)
        XCTAssertEqual(scope.events, [.start, .stop])
        XCTAssertTrue(result.failures.isEmpty)
        let store = LibraryStore(repository: repository)
        try await store.load()
        store.showImportedFolder(root.lastPathComponent)
        let all = store.listing.books
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(all.map(\.id), result.books.map(\.item.id))
        XCTAssertEqual(Set(all.map(\.id)).count, 4)
        XCTAssertEqual(all.filter { $0.displayName == "第1话" }.map(\.totalPages), [2, 1])
        let chapter = try XCTUnwrap(all.first { $0.totalPages == 2 && $0.sourceKind == .imageDirectory })
        try await repository.recordReading(itemID: chapter.id, progress: XCTUnwrap(ReadingProgress(pageIndex: 1, pageCount: 2)), at: .now)
        try await store.load()
        XCTAssertEqual(store.listing.books.filter { $0.readingProgress != nil }.map(\.id), [chapter.id])
        XCTAssertEqual(store.listing.folders.map(\.name), ["系列2", "系列10"])
        XCTAssertEqual(store.listing.folders.map(\.count), [2, 2])
        store.includeSubfolders = false
        XCTAssertTrue(store.listing.books.isEmpty)
        store.selectedManagedPath = "合集/系列2"
        XCTAssertEqual(store.listing.books.map(\.displayName), ["第1话"])
        store.includeSubfolders = true
        XCTAssertEqual(store.listing.books.count, 2)
        store.selectedManagedPath = nil
        XCTAssertFalse(store.includeSubfolders)
        XCTAssertEqual(store.listing.books.count, 4)
        let reader = ReaderPreparationService(repository: repository, bookmarkCoder: coder)
        for book in all {
            let session = try await reader.prepare(itemID: book.id)
            XCTAssertEqual(session.id, book.id)
        }
    }
}

extension DirectoryImportServiceTests {
    func testOneBrokenChildDoesNotBlockSiblingBooks() async throws {
        let root = try makeTemporaryDirectory().appendingPathComponent("父目录")
        try writeTestPNG(to: root.appendingPathComponent("第一部/第1话/1.png"))
        try writeTestPNG(to: root.appendingPathComponent("第二部/第1话/1.png"))
        try Data("broken".utf8).write(to: root.appendingPathComponent("第一部/损坏.cbz"))
        try Data("正文".utf8).write(to: root.appendingPathComponent("第二部/后记.txt"))
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let coder = SystemBookmarkCoder()
        let service = DirectoryImportService(repository: repository, bookmarkCoder: coder)
        let files = FileImportService(repository: repository, bookmarkCoder: coder)
        let result = try await service.importSelection(url: root, files: files)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertTrue(result.failures.first?.contains("第一部/损坏.cbz") == true)
        let saved = try await repository.items()
        XCTAssertEqual(Set(saved.compactMap(\.directoryPath)),
                       ["父目录/第一部/第1话", "父目录/第二部/第1话", "父目录/第二部/后记.txt"])
    }
}
