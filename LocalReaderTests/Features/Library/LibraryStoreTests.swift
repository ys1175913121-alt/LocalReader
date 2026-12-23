import GRDB
import XCTest
@testable import LocalReader

@MainActor
final class LibraryStoreTests: XCTestCase {
    func testProgressSurvivesRescanAndRestoresRecentOrder() async throws {
        let repository = GRDBShelfRepository(database: try .inMemory())
        var unread = ShelfItem.fixture(id: UUID())
        unread.lastOpenedAt = .now // Historical import timestamp.
        try await repository.save(item: unread)
        let sourceID = UUID()
        let book = ShelfItem.fixture(id: UUID(), activeSourceID: sourceID)
        let source = ContentSource.managedFixture(item: book, relativePath: "夏日/1.pdf", id: sourceID)
        let content = ImportedShelfContent(item: book, source: source, manifest: nil)
        try await repository.save(importedContent: content)
        let store = LibraryStore(repository: repository)
        try await store.load()
        store.selectedScope = .recent
        XCTAssertTrue(store.visibleItems.isEmpty)
        store.selectedScope = .all
        store.searchText = " 夏日 "
        XCTAssertEqual(store.visibleItems.map(\.id), [book.id])
        store.searchText = ""
        for index in [1, 3, 2] {
            store.recordReading(itemID: book.id, progress: try XCTUnwrap(ReadingProgress(pageIndex: index, pageCount: 5)))
        }
        await store.flushReadingProgress()
        try await repository.save(importedContent: content)
        let restored = LibraryStore(repository: repository)
        try await restored.load()
        XCTAssertEqual(restored.continueReading?.readingProgress?.pageIndex, 2)
        restored.selectedScope = .recent
        XCTAssertEqual(restored.visibleItems.map(\.id), [book.id])
        restored.selectedScope = .all
        restored.recordReading(itemID: book.id, progress: try XCTUnwrap(ReadingProgress(pageIndex: 4, pageCount: 5)))
        await restored.flushReadingProgress()
        XCTAssertNil(restored.continueReading)
    }

    func testNormalSkippedFilesDoNotShowWarning() async {
        let sync = ManagedLibrarySyncerSpy(result: ManagedLibrarySyncResult(
            importedCount: 0, updatedCount: 0, skippedCount: 50, failures: []
        ))
        let store = LibraryStore(repository: ShelfRepositorySpy(), syncService: sync)
        await store.synchronize()
        XCTAssertNil(store.syncSummary)
    }

    func testLoadBuildsManagedHierarchyAndPathMapping() async throws {
        let book2SourceID = UUID()
        let book10SourceID = UUID()
        let albumSourceID = UUID()
        let book2 = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Book2.cbz",
            activeSourceID: book2SourceID
        )
        let book10 = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Book10.cbz",
            activeSourceID: book10SourceID
        )
        let album = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Album",
            sourceKind: .imageDirectory,
            activeSourceID: albumSourceID
        )
        let repository = ShelfRepositorySpy(
            items: [book10, album, book2],
            sources: [
                .managedFixture(item: book10, relativePath: "A/Book10.cbz", id: book10SourceID),
                .managedFixture(item: album, relativePath: "B/Album", id: albumSourceID),
                .managedFixture(item: book2, relativePath: "A/Book2.cbz", id: book2SourceID),
            ]
        )
        let store = LibraryStore(repository: repository)

        try await store.load()

        XCTAssertEqual(store.managedPathsByItemID[book2.id], "A/Book2.cbz")
        XCTAssertEqual(store.managedPathsByItemID[album.id], "B/Album")
        XCTAssertEqual(store.managedFolderPaths, ["A", "B", "B/Album"])
    }

    func testSelectingFolderPathFiltersDescendantItemsOnly() async throws {
        let rootFileSourceID = UUID()
        let firstSourceID = UUID()
        let descendantSourceID = UUID()
        let otherSourceID = UUID()
        let rootFile = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Root.pdf",
            activeSourceID: rootFileSourceID
        )
        let first = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Book.cbz",
            activeSourceID: firstSourceID
        )
        let descendant = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Chapter.pdf",
            activeSourceID: descendantSourceID
        )
        let other = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Other.pdf",
            activeSourceID: otherSourceID
        )
        let external = ShelfItem.fixture(id: UUID(), originalFileName: "External.pdf")
        let repository = ShelfRepositorySpy(
            items: [rootFile, first, descendant, other, external],
            sources: [
                .managedFixture(item: rootFile, relativePath: "Root.pdf", id: rootFileSourceID),
                .managedFixture(item: first, relativePath: "A/Book.cbz", id: firstSourceID),
                .managedFixture(item: descendant, relativePath: "A/Chapters/Chapter.pdf", id: descendantSourceID),
                .managedFixture(item: other, relativePath: "B/Other.pdf", id: otherSourceID),
            ]
        )
        let store = LibraryStore(repository: repository)
        try await store.load()

        store.selectedManagedPath = "A"

        XCTAssertEqual(Set(store.visibleItems.map(\.id)), Set([first.id, descendant.id]))
    }

    func testSelectingManagedDirectoryIncludesTheDirectoryItemItself() async throws {
        let sourceID = UUID()
        let album = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Album",
            sourceKind: .imageDirectory,
            activeSourceID: sourceID
        )
        let repository = ShelfRepositorySpy(
            items: [album],
            sources: [.managedFixture(item: album, relativePath: "B/Album", id: sourceID)]
        )
        let store = LibraryStore(repository: repository)
        try await store.load()

        store.selectedManagedPath = "B/Album"

        XCTAssertEqual(store.visibleItems.map(\.id), [album.id])
    }

    func testInactiveManagedSourceIsNotPresentedAsPhysicalFileLocation() async throws {
        let externalSourceID = UUID()
        let managedSourceID = UUID()
        let item = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "External.pdf",
            activeSourceID: externalSourceID
        )
        let repository = ShelfRepositorySpy(
            items: [item],
            sources: [
                ContentSource(
                    id: externalSourceID,
                    shelfItemID: item.id,
                    kind: .localFile,
                    bookmarkData: nil,
                    secretReference: nil,
                    displayLocation: "外部位置",
                    managedRelativePath: nil,
                    relativeOutputPath: nil,
                    archiveAccessMode: nil,
                    availability: .available,
                    createdAt: .now,
                    updatedAt: .now
                ),
                .managedFixture(item: item, relativePath: "本地/External.pdf", id: managedSourceID),
            ]
        )
        let store = LibraryStore(repository: repository)

        try await store.load()

        XCTAssertNil(store.managedPathsByItemID[item.id])
        XCTAssertTrue(store.managedFolderPaths.isEmpty)
    }

    func testLoadIncludesIgnoredManagedSources() async throws {
        let ignored = ManagedSourcePreference(
            relativePath: "Book.cbz",
            state: .ignored,
            displayName: "资料",
            ignoredAt: .now
        )
        let repository = ShelfRepositorySpy(ignoredSources: [ignored])
        let store = LibraryStore(repository: repository)

        try await store.load()

        XCTAssertEqual(store.ignoredSources, [ignored])
    }

    func testSynchronizeReloadsLibraryAndBuildsFailureSummary() async throws {
        let repository = ShelfRepositorySpy(items: [.fixture()])
        let syncer = ManagedLibrarySyncerSpy(
            result: ManagedLibrarySyncResult(
                importedCount: 1,
                updatedCount: 2,
                skippedCount: 3,
                failures: [
                    ManagedLibrarySyncFailure(
                        relativePath: "Broken",
                        message: "无法读取"
                    )
                ]
            )
        )
        let store = LibraryStore(repository: repository, syncService: syncer)

        await store.synchronize()

        let callCount = await syncer.callCount
        XCTAssertEqual(callCount, 1)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.syncSummary, L10n.text("新增 %@，更新 %@，跳过 %@，失败 %@。", "1", "2", "3", "1"))
        XCTAssertFalse(store.isSynchronizing)
    }

    func testRestoreIgnoredSourceDeletesPreferenceAndSynchronizes() async throws {
        let ignored = ManagedSourcePreference(
            relativePath: "Book.cbz",
            state: .ignored,
            displayName: "资料",
            ignoredAt: .now
        )
        let repository = ShelfRepositorySpy(ignoredSources: [ignored])
        let syncer = ManagedLibrarySyncerSpy(result: .empty)
        let store = LibraryStore(repository: repository, syncService: syncer)
        try await store.load()

        try await store.restoreIgnoredSource(relativePath: ignored.relativePath)

        let callCount = await syncer.callCount
        XCTAssertTrue(store.ignoredSources.isEmpty)
        XCTAssertEqual(callCount, 1)
    }

    func testRestoreIgnoredSourceQueuesSyncWhenOneIsAlreadyRunning() async throws {
        let ignored = ManagedSourcePreference(
            relativePath: "Book.cbz",
            state: .ignored,
            displayName: "资料",
            ignoredAt: .now
        )
        let repository = ShelfRepositorySpy(ignoredSources: [ignored])
        let syncer = SuspendedFirstManagedLibrarySyncerSpy(result: .empty)
        let store = LibraryStore(repository: repository, syncService: syncer)
        try await store.load()

        let firstSync = Task { await store.synchronize() }
        await syncer.waitUntilFirstCallStarts()

        try await store.restoreIgnoredSource(relativePath: ignored.relativePath)
        await syncer.resumeFirstCall()
        await firstSync.value

        let callCount = await syncer.callCount
        XCTAssertEqual(callCount, 2)
        XCTAssertTrue(store.ignoredSources.isEmpty)
    }

    func testClearIgnoredSourceDeletesPreferenceWithoutSynchronizing() async throws {
        let ignored = ManagedSourcePreference(
            relativePath: "Missing.cbz",
            state: .ignored,
            displayName: "已不存在",
            ignoredAt: .now
        )
        let repository = ShelfRepositorySpy(ignoredSources: [ignored])
        let syncer = ManagedLibrarySyncerSpy(result: .empty)
        let store = LibraryStore(repository: repository, syncService: syncer)
        try await store.load()

        try await store.clearIgnoredSource(relativePath: ignored.relativePath)

        let callCount = await syncer.callCount
        XCTAssertTrue(store.ignoredSources.isEmpty)
        XCTAssertEqual(callCount, 0)
    }

    func testRenameAndMoveRefreshVisibleItems() async throws {
        let repository = ShelfRepositorySpy(items: [.fixture()])
        let store = LibraryStore(repository: repository)
        try await store.load()
        let id = try XCTUnwrap(store.items.first?.id)
        let folder = ShelfFolder(name: "收藏", sortOrder: 0)

        try await store.saveCategory(folder)
        try await store.rename(itemID: id, to: "新名称")
        try await store.move(itemIDs: [id], to: folder.id)

        XCTAssertEqual(store.items.first?.displayName, "新名称")
        XCTAssertEqual(store.items.first?.folderID, folder.id)
    }

    func testBatchMoveRefreshesAllSelectedItemsIntoTargetFolder() async throws {
        let first = ShelfItem.fixture(id: UUID(), originalFileName: "first.cbz")
        let second = ShelfItem.fixture(id: UUID(), originalFileName: "second.cbz")
        let repository = ShelfRepositorySpy(items: [first, second])
        let store = LibraryStore(repository: repository)
        let folder = ShelfFolder(name: "待读", sortOrder: 0)

        try await store.load()
        try await store.saveCategory(folder)
        try await store.move(itemIDs: [first.id, second.id], to: folder.id)

        let movedItems = store.items.filter { [first.id, second.id].contains($0.id) }
        XCTAssertEqual(movedItems.count, 2)
        XCTAssertTrue(movedItems.allSatisfy { $0.folderID == folder.id })
    }

    func testMarkUnavailablePersistsAndRefreshesItemStatus() async throws {
        let item = ShelfItem.fixture()
        let repository = ShelfRepositorySpy(items: [item])
        let store = LibraryStore(repository: repository)

        try await store.markUnavailable(itemID: item.id)

        let persisted = await repository.item(id: item.id)
        XCTAssertEqual(store.items.first?.status, .unavailable)
        XCTAssertEqual(persisted?.status, .unavailable)
    }

    func testMarkUnavailableUpdatesItemAndActiveSource() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let content = makeLibraryContent()
        try await repository.save(importedContent: content)
        let store = LibraryStore(repository: repository)

        try await store.markUnavailable(itemID: content.item.id)

        let savedItem = try await repository.item(id: content.item.id)
        let savedSource = try await repository.source(id: content.source.id)
        XCTAssertEqual(savedItem?.status, .unavailable)
        XCTAssertEqual(savedSource?.availability, .unavailable)
        XCTAssertEqual(store.items.first?.status, .unavailable)
    }

    func testMarkUnavailableRollsBackItemWhenSourceUpdateFails() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let content = makeLibraryContent()
        try await repository.save(importedContent: content)
        try await database.writer.write { db in
            try db.execute(
                sql: """
                CREATE TRIGGER rejectUnavailableSource
                BEFORE UPDATE OF availability ON contentSource
                WHEN NEW.availability = 'unavailable'
                BEGIN SELECT RAISE(ABORT, 'source update rejected'); END
                """
            )
        }
        let store = LibraryStore(repository: repository)

        do {
            try await store.markUnavailable(itemID: content.item.id)
            XCTFail("Expected active source update to fail")
        } catch {}

        let savedItem = try await repository.item(id: content.item.id)
        let savedSource = try await repository.source(id: content.source.id)
        XCTAssertEqual(savedItem?.status, .available)
        XCTAssertEqual(savedSource?.availability, .available)
    }

    func testMarkUnavailableWithoutActiveSourceStillUpdatesItem() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let item = ShelfItem.fixture(id: UUID())
        try await repository.save(item: item)
        let store = LibraryStore(repository: repository)

        try await store.markUnavailable(itemID: item.id)

        let savedItem = try await repository.item(id: item.id)
        XCTAssertEqual(savedItem?.status, .unavailable)
    }

    func testRefreshAfterRelocationReloadsReboundItem() async throws {
        let old = ShelfItem.fixture(originalFileName: "old.cbz")
        let repository = ShelfRepositorySpy(items: [old])
        let store = LibraryStore(repository: repository)
        var rebound = old
        rebound.rebindSource(
            originalFileName: "new.cbz",
            bookmarkData: Data("new".utf8),
            fingerprint: "new-fingerprint"
        )
        await repository.save(item: rebound)

        try await store.refreshAfterRelocation()

        XCTAssertEqual(store.items.first?.originalFileName, "new.cbz")
        XCTAssertEqual(store.items.first?.fileFingerprint, "new-fingerprint")
    }
}

private actor ManagedLibrarySyncerSpy: ManagedLibrarySyncing {
    private(set) var callCount = 0
    let result: ManagedLibrarySyncResult

    init(result: ManagedLibrarySyncResult) {
        self.result = result
    }

    func synchronize() -> ManagedLibrarySyncResult {
        callCount += 1
        return result
    }
}

private actor SuspendedFirstManagedLibrarySyncerSpy: ManagedLibrarySyncing {
    private(set) var callCount = 0
    private let result: ManagedLibrarySyncResult
    private var firstCallStartedWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstCallContinuation: CheckedContinuation<Void, Never>?

    init(result: ManagedLibrarySyncResult) {
        self.result = result
    }

    func synchronize() async -> ManagedLibrarySyncResult {
        callCount += 1
        guard callCount == 1 else { return result }

        firstCallStartedWaiters.forEach { $0.resume() }
        firstCallStartedWaiters.removeAll()
        await withCheckedContinuation { continuation in
            firstCallContinuation = continuation
        }
        return result
    }

    func waitUntilFirstCallStarts() async {
        guard callCount == 0 else { return }
        await withCheckedContinuation { continuation in
            firstCallStartedWaiters.append(continuation)
        }
    }

    func resumeFirstCall() {
        firstCallContinuation?.resume()
        firstCallContinuation = nil
    }
}

private extension ManagedLibrarySyncResult {
    static let empty = ManagedLibrarySyncResult(
        importedCount: 0,
        updatedCount: 0,
        skippedCount: 0,
        failures: []
    )
}

private func makeLibraryContent() -> ImportedShelfContent {
    let itemID = UUID()
    let sourceID = UUID()
    let item = ShelfItem.fixture(
        id: itemID,
        originalFileName: "source.cbz",
        sourceKind: .archive,
        readerKind: .imagePages,
        activeSourceID: sourceID,
        manifestRevision: 0,
        indexStatus: .idle
    )
    let source = ContentSource(
        id: sourceID,
        shelfItemID: itemID,
        kind: .archive,
        bookmarkData: Data("bookmark".utf8),
        secretReference: nil,
        displayLocation: "source.cbz",
        managedRelativePath: nil,
        relativeOutputPath: nil,
        archiveAccessMode: .direct,
        availability: .available,
        createdAt: .now,
        updatedAt: .now
    )
    return ImportedShelfContent(item: item, source: source, manifest: nil)
}

extension LibraryStoreTests {
    func testRecentDeskAndShelfOrderAreIndependent() async throws {
        var first = ShelfItem.fixture(id: UUID(), createdAt: .distantPast, originalFileName: "卷2.cbz", format: .cbz)
        var second = ShelfItem.fixture(id: UUID(), originalFileName: "卷10.pdf", format: .pdf)
        var third = ShelfItem.fixture(id: UUID(), createdAt: .distantFuture, originalFileName: "卷11", sourceKind: .imageDirectory)
        first.readingProgress = ReadingProgress(pageIndex: 3, pageCount: 10)
        second.readingProgress = ReadingProgress(pageIndex: 1, pageCount: 2)
        first.lastOpenedAt = .distantPast
        second.lastOpenedAt = .now
        third.lastOpenedAt = .distantFuture
        let store = LibraryStore(repository: ShelfRepositorySpy(items: [second, third, first]))
        try await store.load()
        store.sort = .title
        XCTAssertEqual(store.visibleItems.map(\.id), [first.id, second.id, third.id])
        store.sort = .oldest
        XCTAssertEqual(store.visibleItems.first?.id, first.id)
        store.sort = .newest
        XCTAssertEqual(store.visibleItems.first?.id, third.id)
        store.sort = .progress
        XCTAssertEqual(store.visibleItems.first?.id, second.id)
        store.sort = .recent
        XCTAssertEqual(store.visibleItems.last?.id, third.id)
        store.filter = .comics
        XCTAssertEqual(store.visibleItems.map(\.id), [first.id, third.id])
        store.filter = .pdf
        XCTAssertEqual(store.visibleItems.map(\.id), [second.id])
        store.filter = .all
        store.selectedScope = .recent
        store.sort = .title
        XCTAssertEqual(store.visibleItems.map(\.id), [second.id, first.id])
        XCTAssertEqual(store.deskBooks.map(\.id), [first.id])
    }

    func testAliasSurvivesStaleRescanAndSearchesBothNames() async throws {
        let repository = GRDBShelfRepository(database: try .inMemory())
        let sourceID = UUID()
        let item = ShelfItem.fixture(id: UUID(), originalFileName: "一号线外.pdf", format: .pdf, activeSourceID: sourceID)
        let source = ContentSource.managedFixture(item: item, relativePath: item.originalFileName, id: sourceID)
        let stale = ImportedShelfContent(item: item, source: source, manifest: nil)
        try await repository.save(importedContent: stale)
        let store = LibraryStore(repository: repository)
        try await store.editBook(id: item.id, name: "  通勤 / 重读  ", cover: .keep)
        try await repository.save(importedContent: stale)
        try await store.load()
        XCTAssertEqual(store.items.first?.displayName, "通勤 / 重读")
        XCTAssertEqual(store.items.first?.originalFileName, "一号线外.pdf")
        for query in ["通勤", "一号线外"] {
            store.searchText = query
            XCTAssertEqual(store.visibleItems.first?.id, item.id)
        }
    }

    func testCountingIgnoresPunctuationAndStaleJobsDoNotWin() async throws {
        XCTAssertEqual(BookStatistics.count("一 号 线 外。\nAb-12！🙂"), 8)
        let repository = GRDBShelfRepository(database: try .inMemory())
        let item = ShelfItem.fixture(id: UUID(), format: .pdf)
        try await repository.save(item: item)
        try await repository.saveStatistics(id: item.id, fingerprint: item.fileFingerprint,
                                            statistics: .init(pages: 23, characters: 450))
        try await repository.saveStatistics(id: item.id, fingerprint: "stale",
                                            statistics: .init(pages: 1, characters: 2))
        let found = try await repository.item(id: item.id)
        XCTAssertEqual(found?.totalPages, 23)
        XCTAssertEqual(found?.characterCount, 450)
        var changed = item
        changed.fileFingerprint = "other"
        try await repository.save(item: changed)
        let updated = try await repository.item(id: item.id)
        XCTAssertNil(updated?.characterCount)
        XCTAssertNil(updated?.totalPages)
    }
}

extension LibraryStoreTests {
    func testAllFilesIncludesEveryVolumeBeforeBundledExamples() async throws {
        let date = Date(timeIntervalSince1970: 123)
        let personal = (1...417).map { number in
            var book = ShelfItem.fixture(id: UUID(), createdAt: date, originalFileName: "卷\(number)",
                                         sourceKind: .imageDirectory, readerKind: .imagePages)
            book.directoryPath = "漫画/连载/" + book.originalFileName
            return book
        }
        let samples = SampleBook.allCases.map { sample in
            var book = ShelfItem.fixture(id: UUID(), originalFileName: sample.rawValue + ".pdf")
            book.bookmarkData = sample.bookmark
            return book
        }
        let store = LibraryStore(repository: ShelfRepositorySpy(items: samples + personal.reversed()))
        try await store.load()
        XCTAssertTrue(store.listing.folders.isEmpty)
        XCTAssertEqual(store.listing.books.count, 423)
        XCTAssertEqual(store.listing.books.prefix(417).map(\.id), personal.map(\.id))
        XCTAssertEqual(store.listing.books.suffix(6).compactMap(\.sample).count, 6)
        XCTAssertEqual(store.homeBooks.first?.id, personal.first?.id)
        store.selectedManagedPath = "漫画"
        XCTAssertEqual(store.listing.folders.first?.count, 417)
        store.selectedManagedPath = "漫画/连载"
        XCTAssertEqual(store.listing.books.count, 417)
        store.selectedManagedPath = nil
        store.searchText = "卷417"
        XCTAssertEqual(store.listing.books.map(\.id), [personal[416].id])
        store.searchText = ""
        store.recordReading(itemID: personal[416].id, progress: ReadingProgress(pageIndex: 2, pageCount: 5)!)
        XCTAssertEqual(store.homeBooks.first?.id, personal[416].id)
        XCTAssertEqual(store.listing.books.last(where: { $0.sample == nil })?.readingProgress?.pageIndex, 2)
    }
}

extension LibraryStoreTests {
    func testCancelledRefreshNeverPresentsFailureAndCanRefreshAgain() async throws {
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let sync = SuspendedFirstManagedLibrarySyncerSpy(result: .empty)
        let store = LibraryStore(repository: repository, syncService: sync)
        let refresh = Task { await store.synchronize() }
        await sync.waitUntilFirstCallStarts()
        refresh.cancel()
        try await repository.save(item: .fixture(id: UUID()))
        await sync.resumeFirstCall()
        await refresh.value
        XCTAssertNil(store.lastError)
        XCTAssertFalse(store.isSynchronizing)
        XCTAssertEqual(store.items.count, 1)
        await store.synchronize()
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.items.count, 1)
    }

    func testCancellationCannotReplaceRealError() {
        let store = LibraryStore(repository: ShelfRepositorySpy())
        store.report(DirectoryIndexError.noImages)
        store.report(CancellationError())
        XCTAssertEqual(store.lastError, DirectoryIndexError.noImages.errorDescription)
    }
}

extension LibraryStoreTests {
    func testPrivateProgressFlushKeepsLastPageAcrossBooks() async throws {
        let repo = GRDBShelfRepository(database: try .inMemory())
        let a = ShelfItem.fixture(id: UUID()), b = ShelfItem.fixture(id: UUID())
        try await repo.save(item: a)
        try await repo.save(item: b)
        let store = LibraryStore(repository: repo, coalesceProgress: true)
        try await store.load()
        for i in 1...15 {
            store.recordReading(itemID: a.id, progress: try XCTUnwrap(.init(pageIndex: i, pageCount: 20)))
        }
        let before = try await repo.item(id: a.id)
        XCTAssertNil(before?.readingProgress)
        store.recordReading(itemID: b.id, progress: try XCTUnwrap(.init(pageIndex: 2, pageCount: 20)))
        await store.flushReadingProgress()
        let first = try await repo.item(id: a.id), second = try await repo.item(id: b.id)
        XCTAssertEqual(first?.readingProgress?.pageIndex, 15)
        XCTAssertEqual(second?.readingProgress?.pageIndex, 2)
    }
}
