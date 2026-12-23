import GRDB
import XCTest
@testable import LocalReader

final class ShelfRepositoryTests: XCTestCase {
    func testCategoryChangesSurviveReloadAndKeepBooksAndProgress() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let a = ShelfItem.fixture(id: UUID(), originalFileName: "a.cbz")
        let b = ShelfItem.fixture(id: UUID(), originalFileName: "b.pdf")
        try await repository.save(item: a)
        try await repository.save(item: b)
        let progress = try XCTUnwrap(ReadingProgress(pageIndex: 3, pageCount: 50))
        try await repository.recordReading(itemID: a.id, progress: progress, at: .now)
        var folder = ShelfFolder(name: "  Comics  ", sortOrder: 0)
        try await repository.save(folder: folder, adding: [a.id, b.id])
        do {
            try await repository.save(folder: ShelfFolder(name: "comics", sortOrder: 1), adding: [a.id])
            XCTFail("Duplicate category")
        } catch is CategoryNameError {}
        let other = ShelfFolder(name: "Books", sortOrder: 1)
        try await repository.save(folder: other, adding: [b.id])
        folder.name = "Finished"
        try await repository.save(folder: folder, removing: [b.id])
        let reloaded = GRDBShelfRepository(database: database)
        let folders = try await reloaded.folders()
        XCTAssertEqual(folders.map(\.name), ["Finished", "Books"])
        let moved = try await reloaded.item(id: b.id)
        XCTAssertEqual(moved?.folderID, other.id)
        let assigned = try await reloaded.item(id: a.id)
        XCTAssertEqual(assigned?.folderID, folder.id)
        try await reloaded.deleteFolder(id: folder.id)
        let remaining = try await reloaded.items()
        XCTAssertEqual(remaining.count, 2)
        let unassigned = try XCTUnwrap(remaining.first { $0.id == a.id })
        XCTAssertNil(unassigned.folderID)
        XCTAssertEqual(unassigned.readingProgress, progress)
        XCTAssertEqual(unassigned.originalFileName, a.originalFileName)
        XCTAssertEqual(unassigned.bookmarkData, a.bookmarkData)
        XCTAssertEqual(remaining.first { $0.id == b.id }?.folderID, other.id)
    }

    func testRemoveManagedItemCreatesIgnoreRecordWithoutDeletingSourceFile() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let fileURL = try fixtureURL("managed.pdf")
        let itemID = UUID()
        let sourceID = UUID()
        let item = ShelfItem.fixture(
            id: itemID,
            originalFileName: "managed.pdf",
            sourceKind: .localFile,
            readerKind: .pdf,
            activeSourceID: sourceID
        )
        var renamed = item
        renamed.rename(to: "我的资料")
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: .localFile,
            bookmarkData: Data(fileURL.path.utf8),
            secretReference: nil,
            displayLocation: "managed.pdf",
            managedRelativePath: "managed.pdf",
            relativeOutputPath: nil,
            archiveAccessMode: nil,
            availability: .available,
            createdAt: .now,
            updatedAt: .now
        )
        try await repository.save(
            importedContent: ImportedShelfContent(
                item: renamed,
                source: source,
                manifest: nil
            )
        )

        try await repository.remove(itemIDs: [itemID])

        let removedItem = try await repository.item(id: itemID)
        let removedSource = try await repository.source(id: sourceID)
        let ignoredSources = try await repository.ignoredManagedSources()
        let ignoredAt = try XCTUnwrap(ignoredSources.first?.ignoredAt)
        XCTAssertNil(removedItem)
        XCTAssertNil(removedSource)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(
            ignoredSources,
            [
                ManagedSourcePreference(
                    relativePath: "managed.pdf",
                    state: .ignored,
                    displayName: "我的资料",
                    ignoredAt: ignoredAt
                )
            ]
        )
    }

    func testRemoveExternalItemDoesNotCreateIgnoreRecord() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let content = makeImportedContent(includeManifest: false)
        try await repository.save(importedContent: content)

        try await repository.remove(itemIDs: [content.item.id])

        let removedItem = try await repository.item(id: content.item.id)
        let removedSource = try await repository.source(id: content.source.id)
        let ignoredSources = try await repository.ignoredManagedSources()
        XCTAssertNil(removedItem)
        XCTAssertNil(removedSource)
        XCTAssertTrue(ignoredSources.isEmpty)
    }

    func testRestoreManagedPathDeletesOnlyIgnoreRecord() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let restored = makeImportedContent(
            managedRelativePath: "Album",
            includeManifest: false
        )
        let retained = makeImportedContent(
            managedRelativePath: "Book.cbz",
            includeManifest: false
        )
        try await repository.save(importedContent: restored)
        try await repository.save(importedContent: retained)
        try await repository.remove(itemIDs: [restored.item.id, retained.item.id])

        try await repository.restoreManagedSource(relativePath: "Album")

        let ignoredSources = try await repository.ignoredManagedSources()
        XCTAssertEqual(ignoredSources.map(\.relativePath), ["Book.cbz"])
    }

    func testManagedSourcesReturnsOnlySourcesWithManagedRelativePath() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let managed = makeImportedContent(
            managedRelativePath: "Book.cbz",
            includeManifest: false
        )
        let external = makeImportedContent(includeManifest: false)
        try await repository.save(importedContent: managed)
        try await repository.save(importedContent: external)

        let sources = try await repository.managedSources()

        XCTAssertEqual(sources, [managed.source])
    }

    func testRemoveManagedItemRollsBackIgnoreRecordWhenDeleteFails() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let first = makeImportedContent(
            managedRelativePath: "First.cbz",
            includeManifest: false
        )
        let second = makeImportedContent(
            managedRelativePath: "Second.cbz",
            includeManifest: false
        )
        try await repository.save(importedContent: first)
        try await repository.save(importedContent: second)
        try await database.writer.write { db in
            try db.execute(sql: """
                CREATE TRIGGER rejectManagedShelfDelete
                BEFORE DELETE ON shelfItem
                WHEN OLD.id = '\(second.item.id.uuidString.lowercased())'
                BEGIN SELECT RAISE(ABORT, 'delete rejected'); END
                """)
        }

        do {
            try await repository.remove(itemIDs: [first.item.id, second.item.id])
            XCTFail("Expected shelf deletion to fail")
        } catch {}

        let savedFirst = try await repository.item(id: first.item.id)
        let savedSecond = try await repository.item(id: second.item.id)
        let ignoredSources = try await repository.ignoredManagedSources()
        XCTAssertNotNil(savedFirst)
        XCTAssertNotNil(savedSecond)
        XCTAssertTrue(ignoredSources.isEmpty)
    }

    func testRemoveUsesManagedSourceWhenAnotherSourceIsActive() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let external = makeImportedContent(includeManifest: false)
        let managed = makeSource(
            shelfItemID: external.item.id,
            managedRelativePath: "Book.cbz",
            availability: .available
        )
        try await repository.save(importedContent: external)
        try await database.writer.write { db in
            try ContentSourceRecord(managed).insert(db)
        }

        try await repository.remove(itemIDs: [external.item.id])

        let ignoredPaths = try await repository.ignoredManagedSources().map(\.relativePath)
        XCTAssertEqual(
            ignoredPaths,
            ["Book.cbz"]
        )
    }

    func testMarkManagedSourceAvailableUpdatesManagedSourceWhenAnotherSourceIsActive() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let availableExternal = makeImportedContent(includeManifest: false)
        var unavailableItem = availableExternal.item
        unavailableItem.status = .unavailable
        let external = ImportedShelfContent(
            item: unavailableItem,
            source: availableExternal.source,
            manifest: nil
        )
        let managed = makeSource(
            shelfItemID: external.item.id,
            managedRelativePath: "Book.cbz",
            availability: .unavailable
        )
        try await repository.save(importedContent: external)
        try await database.writer.write { db in
            try ContentSourceRecord(managed).insert(db)
        }

        try await repository.markManagedSourceAvailable(itemID: external.item.id)

        let savedItem = try await repository.item(id: external.item.id)
        let savedManagedSource = try await repository.source(id: managed.id)
        XCTAssertEqual(savedItem?.status, .available)
        XCTAssertEqual(savedManagedSource?.availability, .available)
    }

    func testMarkManagedSourceAvailableLeavesItemUnchangedWithoutManagedSource() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let availableExternal = makeImportedContent(includeManifest: false)
        var unavailableItem = availableExternal.item
        unavailableItem.status = .unavailable
        let external = ImportedShelfContent(
            item: unavailableItem,
            source: availableExternal.source,
            manifest: nil
        )
        try await repository.save(importedContent: external)

        try await repository.markManagedSourceAvailable(itemID: external.item.id)

        let savedItem = try await repository.item(id: external.item.id)
        XCTAssertEqual(savedItem?.status, .unavailable)
    }

    func testImportedDirectoryPersistsItemSourceAndOrderedPagesInOneTransaction() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let itemID = UUID()
        let sourceID = UUID()
        let item = ShelfItem.fixture(
            id: itemID,
            originalFileName: "Chapter Set",
            sourceKind: .imageDirectory,
            readerKind: .imagePages,
            activeSourceID: sourceID,
            manifestRevision: 1,
            indexStatus: .ready
        )
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: .imageDirectory,
            bookmarkData: Data("bookmark".utf8),
            secretReference: nil,
            displayLocation: "Chapter Set",
            managedRelativePath: nil,
            relativeOutputPath: nil,
            archiveAccessMode: nil,
            availability: .available,
            createdAt: .now,
            updatedAt: .now
        )
        let pages = ["Chapter 1/1.png", "Chapter 1/2.png"].enumerated().map {
            PageRecord(
                id: "page-\($0.offset)",
                shelfItemID: itemID,
                sourceID: sourceID,
                pageIndex: $0.offset,
                relativePath: $0.element,
                chapterPath: "Chapter 1",
                mediaType: .png,
                byteCount: 100,
                pixelWidth: nil,
                pixelHeight: nil,
                sourceLocator: $0.element,
                modifiedAt: nil,
                checksum: nil
            )
        }
        let manifest = PageManifest(
            shelfItemID: itemID,
            sourceID: sourceID,
            revision: 1,
            sourceFingerprint: "fingerprint",
            pages: pages,
            skippedCount: 0,
            generatedAt: .now
        )

        try await repository.save(
            importedContent: ImportedShelfContent(
                item: item,
                source: source,
                manifest: manifest
            )
        )

        let savedItem = try await repository.item(id: itemID)
        let savedSource = try await repository.source(id: sourceID)
        let savedManifest = try await repository.manifest(shelfItemID: itemID)

        XCTAssertEqual(savedItem?.activeSourceID, sourceID)
        XCTAssertEqual(savedSource, source)
        XCTAssertEqual(savedManifest?.pages, pages)
        let cover = try await repository.firstPage(shelfItemID: itemID, sourceID: sourceID)
        let unrelated = try await repository.firstPage(shelfItemID: itemID, sourceID: UUID())
        XCTAssertEqual(cover, pages.first)
        XCTAssertNil(unrelated)
    }

    func testRenameAndMovePersistWithoutChangingOriginalName() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let folder = ShelfFolder(name: "收藏", sortOrder: 0)
        try await repository.save(folder: folder)
        let item = ShelfItem.fixture(originalFileName: "raw.cbz")
        try await repository.save(item: item)

        try await repository.rename(itemID: item.id, displayName: "显示名称")
        try await repository.move(itemIDs: [item.id], to: folder.id)

        let fetched = try await repository.item(id: item.id)
        let persisted = try XCTUnwrap(fetched)
        XCTAssertEqual(persisted.originalFileName, "raw.cbz")
        XCTAssertEqual(persisted.displayName, "显示名称")
        XCTAssertEqual(persisted.folderID, folder.id)
    }

    func testSaveManagedMutationUpdatesItemSourceAndSingleImageManifestInOneTransaction() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let content = makeImportedContent(
            managedRelativePath: "Cover.png",
            includeManifest: false
        )
        try await repository.save(importedContent: content)
        var item = content.item
        item.rebindSource(
            originalFileName: "Front.png",
            bookmarkData: Data("new-bookmark".utf8),
            fingerprint: "new-fingerprint"
        )
        item.rename(to: "Front")
        var source = content.source
        source.bookmarkData = item.bookmarkData
        source.displayLocation = "Images/Front.png"
        source.managedRelativePath = "Images/Front.png"
        source.updatedAt = .now
        let manifest = SingleImageManifest.make(item: item, source: source)

        try await repository.saveManagedMutation(
            item: item,
            source: source,
            manifest: manifest
        )

        let savedItem = try await repository.item(id: item.id)
        let savedSource = try await repository.source(id: source.id)
        let savedManifest = try await repository.manifest(shelfItemID: item.id)
        XCTAssertEqual(savedItem?.id, item.id)
        XCTAssertEqual(savedItem?.activeSourceID, item.activeSourceID)
        XCTAssertEqual(savedItem?.originalFileName, item.originalFileName)
        XCTAssertEqual(savedItem?.displayName, item.displayName)
        XCTAssertEqual(savedItem?.bookmarkData, item.bookmarkData)
        XCTAssertEqual(savedItem?.fileFingerprint, item.fileFingerprint)
        XCTAssertEqual(savedSource?.id, source.id)
        XCTAssertEqual(savedSource?.shelfItemID, source.shelfItemID)
        XCTAssertEqual(savedSource?.bookmarkData, source.bookmarkData)
        XCTAssertEqual(savedSource?.displayLocation, source.displayLocation)
        XCTAssertEqual(savedSource?.managedRelativePath, source.managedRelativePath)
        XCTAssertEqual(savedSource?.availability, source.availability)
        XCTAssertEqual(savedManifest?.pages.map(\.sourceLocator), ["Front.png"])
    }

    func testSaveImportedContentRejectsSourceOwnedByAnotherItemWithoutPartialWrites() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let existingItem = ShelfItem.fixture(id: UUID())
        try await repository.save(item: existingItem)
        let persistedExistingItem = try await repository.item(id: existingItem.id)
        let importedContent = makeImportedContent(sourceShelfItemID: existingItem.id)

        do {
            try await repository.save(importedContent: importedContent)
            XCTFail("Expected mismatched source ownership to be rejected")
        } catch {}

        let savedItem = try await repository.item(id: importedContent.item.id)
        let savedSource = try await repository.source(id: importedContent.source.id)
        let unchangedExistingItem = try await repository.item(id: existingItem.id)
        XCTAssertNil(savedItem)
        XCTAssertNil(savedSource)
        XCTAssertEqual(unchangedExistingItem, persistedExistingItem)
    }

    func testSaveImportedContentRejectsForeignManifestWithoutChangingExistingManifest() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let existingContent = makeImportedContent()
        try await repository.save(importedContent: existingContent)
        let importedContent = makeImportedContent(
            manifestShelfItemID: existingContent.item.id
        )

        do {
            try await repository.save(importedContent: importedContent)
            XCTFail("Expected mismatched manifest ownership to be rejected")
        } catch {}

        let savedItem = try await repository.item(id: importedContent.item.id)
        let savedSource = try await repository.source(id: importedContent.source.id)
        let unchangedManifest = try await repository.manifest(
            shelfItemID: existingContent.item.id
        )
        XCTAssertNil(savedItem)
        XCTAssertNil(savedSource)
        XCTAssertEqual(unchangedManifest, existingContent.manifest)
    }

    func testSaveImportedContentRejectsForeignAndNoncontiguousPages() async throws {
        for invalidPage in InvalidPageCase.allCases {
            let database = try AppDatabase.inMemory()
            let repository = GRDBShelfRepository(database: database)
            let existingContent = makeImportedContent(includeManifest: false)
            try await repository.save(importedContent: existingContent)

            let importedContent: ImportedShelfContent
            switch invalidPage {
            case .foreignShelfItem:
                importedContent = makeImportedContent(
                    pageShelfItemID: existingContent.item.id
                )
            case .foreignSource:
                importedContent = makeImportedContent(
                    pageSourceID: existingContent.source.id
                )
            case .noncontiguousIndex:
                importedContent = makeImportedContent(pageIndices: [1])
            }

            do {
                try await repository.save(importedContent: importedContent)
                XCTFail("Expected \(invalidPage.rawValue) page to be rejected")
            } catch {}

            let savedItem = try await repository.item(id: importedContent.item.id)
            let savedSource = try await repository.source(id: importedContent.source.id)
            XCTAssertNil(savedItem, invalidPage.rawValue)
            XCTAssertNil(savedSource, invalidPage.rawValue)
        }
    }

    func testSaveImportedContentRejectsNegativeManifestMetadata() async throws {
        for invalidMetadata in InvalidManifestMetadata.allCases {
            let database = try AppDatabase.inMemory()
            let repository = GRDBShelfRepository(database: database)
            let importedContent: ImportedShelfContent
            switch invalidMetadata {
            case .itemRevision:
                importedContent = makeImportedContent(itemManifestRevision: -1)
            case .manifestRevision:
                importedContent = makeImportedContent(manifestRevision: -1)
            case .skippedCount:
                importedContent = makeImportedContent(skippedCount: -1)
            case .pageByteCount:
                importedContent = makeImportedContent(pageByteCount: -1)
            }

            do {
                try await repository.save(importedContent: importedContent)
                XCTFail("Expected negative \(invalidMetadata.rawValue) to be rejected")
            } catch {}

            let savedSource = try await repository.source(id: importedContent.source.id)
            XCTAssertNil(savedSource, invalidMetadata.rawValue)
        }
    }

    func testSaveImportedContentReplacesLongManifestWithEmptyManifest() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let original = makeImportedContent(pageIndices: [0, 1, 2])
        try await repository.save(importedContent: original)
        let replacement = makeImportedContent(
            itemID: original.item.id,
            sourceID: original.source.id,
            pageIndices: [],
            itemManifestRevision: 2,
            manifestRevision: 2
        )

        try await repository.save(importedContent: replacement)

        let fetchedManifest = try await repository.manifest(shelfItemID: original.item.id)
        let savedManifest = try XCTUnwrap(fetchedManifest)
        let storedCounts = try await database.writer.read { db in
            let manifestPageCount = try Int.fetchOne(
                db,
                sql: "SELECT pageCount FROM pageManifest WHERE shelfItemID = ?",
                arguments: [original.item.id.uuidString.lowercased()]
            )
            let pageRowCount = try PageRecordRow
                .filter(
                    Column("shelfItemID")
                        == original.item.id.uuidString.lowercased()
                )
                .fetchCount(db)
            return (manifestPageCount, pageRowCount)
        }

        XCTAssertEqual(savedManifest.revision, 2)
        XCTAssertTrue(savedManifest.pages.isEmpty)
        XCTAssertEqual(storedCounts.0, 0)
        XCTAssertEqual(storedCounts.1, 0)
    }
}

private enum InvalidPageCase: String, CaseIterable {
    case foreignShelfItem
    case foreignSource
    case noncontiguousIndex
}

private enum InvalidManifestMetadata: String, CaseIterable {
    case itemRevision
    case manifestRevision
    case skippedCount
    case pageByteCount
}

private func makeImportedContent(
    itemID: UUID = UUID(),
    sourceID: UUID = UUID(),
    sourceShelfItemID: UUID? = nil,
    manifestShelfItemID: UUID? = nil,
    manifestSourceID: UUID? = nil,
    pageShelfItemID: UUID? = nil,
    pageSourceID: UUID? = nil,
    pageIndices: [Int] = [0],
    itemManifestRevision: Int = 1,
    manifestRevision: Int = 1,
    skippedCount: Int = 0,
    pageByteCount: Int64 = 100,
    managedRelativePath: String? = nil,
    includeManifest: Bool = true
) -> ImportedShelfContent {
    let item = ShelfItem.fixture(
        id: itemID,
        originalFileName: "Chapter Set",
        sourceKind: .imageDirectory,
        readerKind: .imagePages,
        activeSourceID: sourceID,
        manifestRevision: itemManifestRevision,
        indexStatus: .ready
    )
    let source = ContentSource(
        id: sourceID,
        shelfItemID: sourceShelfItemID ?? itemID,
        kind: .imageDirectory,
        bookmarkData: Data("bookmark".utf8),
        secretReference: nil,
        displayLocation: "Chapter Set",
        managedRelativePath: managedRelativePath,
        relativeOutputPath: nil,
        archiveAccessMode: nil,
        availability: .available,
        createdAt: .now,
        updatedAt: .now
    )
    let manifest: PageManifest?
    if includeManifest {
        let pages = pageIndices.enumerated().map { offset, pageIndex in
            PageRecord(
                id: "\(sourceID.uuidString.lowercased())-page-\(offset)",
                shelfItemID: pageShelfItemID ?? itemID,
                sourceID: pageSourceID ?? sourceID,
                pageIndex: pageIndex,
                relativePath: "Chapter 1/\(offset + 1).png",
                chapterPath: "Chapter 1",
                mediaType: .png,
                byteCount: pageByteCount,
                pixelWidth: nil,
                pixelHeight: nil,
                sourceLocator: "Chapter 1/\(offset + 1).png",
                modifiedAt: nil,
                checksum: nil
            )
        }
        manifest = PageManifest(
            shelfItemID: manifestShelfItemID ?? itemID,
            sourceID: manifestSourceID ?? sourceID,
            revision: manifestRevision,
            sourceFingerprint: "fingerprint",
            pages: pages,
            skippedCount: skippedCount,
            generatedAt: .now
        )
    } else {
        manifest = nil
    }
    return ImportedShelfContent(item: item, source: source, manifest: manifest)
}

private func makeSource(
    shelfItemID: UUID,
    managedRelativePath: String?,
    availability: SourceAvailability
) -> ContentSource {
    ContentSource(
        id: UUID(),
        shelfItemID: shelfItemID,
        kind: .archive,
        bookmarkData: Data("bookmark".utf8),
        secretReference: nil,
        displayLocation: managedRelativePath ?? "External.cbz",
        managedRelativePath: managedRelativePath,
        relativeOutputPath: nil,
        archiveAccessMode: .direct,
        availability: availability,
        createdAt: .now,
        updatedAt: .now
    )
}

extension ShelfRepositoryTests {
    func testBundledBooksInstallOnceAndRestoreOnlyRemovedCopies() async throws {
        let repository = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let importer = FileImportService(repository: repository, bookmarkCoder: SystemBookmarkCoder())
        let personal = ShelfItem.fixture(id: UUID(), originalFileName: "月球旅店.pdf")
        try await repository.save(item: personal)
        try await repository.installSamples(using: importer)
        let initial = try await repository.items()
        XCTAssertEqual(initial.count, 7)
        XCTAssertEqual(Set(initial.compactMap(\.sample)), Set(SampleBook.allCases))
        for item in initial where item.sample != nil && item.format == .pdf {
            let statistics = try await BookStatistics.inspect(item, repository: repository)
            XCTAssertEqual(statistics.pages, 5)
            XCTAssertGreaterThan(statistics.characters, 180)
        }
        let night = try XCTUnwrap(initial.first { $0.sample == .night })
        let manifest = try await repository.manifest(shelfItemID: night.id)
        XCTAssertEqual(manifest?.pages.count, 4)
        let moon = try XCTUnwrap(initial.first { $0.sample == .moon })
        try await repository.editBook(id: moon.id, name: "我的备注", cover: .keep)
        let page = try XCTUnwrap(ReadingProgress(pageIndex: 2, pageCount: 5))
        try await repository.recordReading(itemID: moon.id, progress: page, at: .now)
        try await repository.remove(itemIDs: [night.id])
        try await repository.installSamples(using: importer)
        let after = try await repository.items()
        XCTAssertEqual(after.count, 6)
        XCTAssertFalse(after.contains { $0.sample == .night })
        try await repository.installSamples(using: importer, restoring: true)
        let restored = try await repository.items()
        XCTAssertEqual(restored.count, 7)
        XCTAssertTrue(restored.contains { $0.sample == .night })
        XCTAssertTrue(restored.contains { $0.id == personal.id && $0.sample == nil })
        let retained = try XCTUnwrap(restored.first { $0.id == moon.id })
        XCTAssertEqual(retained.displayName, "我的备注")
        XCTAssertEqual(retained.readingProgress, page)
    }
}
