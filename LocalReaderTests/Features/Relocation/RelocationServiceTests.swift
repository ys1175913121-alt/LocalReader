import GRDB
import XCTest
@testable import LocalReader

final class RelocationServiceTests: XCTestCase {
    func testRebindPreservesDisplayNameFolderAndIdentity() async throws {
        let folderID = UUID()
        var old = ShelfItem.fixture(originalFileName: "old.cbz")
        old.rename(to: "自定义名称")
        old.move(to: folderID)
        old.status = .unavailable
        let repository = ShelfRepositorySpy(items: [old])
        let service = RelocationService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )

        let rebound = try await service.rebind(item: old, to: try fixtureURL("new.cbz"))

        XCTAssertEqual(rebound.id, old.id)
        XCTAssertEqual(rebound.displayName, "自定义名称")
        XCTAssertEqual(rebound.folderID, folderID)
        XCTAssertEqual(rebound.originalFileName, "new.cbz")
        XCTAssertEqual(rebound.status, .available)
    }

    func testRebindBalancesSecurityScopedAccess() async throws {
        let manager = RelocationScopeManagerSpy()
        let service = RelocationService(
            repository: ShelfRepositorySpy(),
            bookmarkCoder: BookmarkCoderStub(),
            securityScope: SecurityScope(manager: manager)
        )

        _ = try await service.rebind(
            item: .fixture(originalFileName: "old.cbz"),
            to: try fixtureURL("new.cbz")
        )

        XCTAssertEqual(manager.events, [.start, .stop])
    }

    func testRebindUpdatesActiveSourceAndPreservesManifest() async throws {
        let itemID = UUID()
        let sourceID = UUID()
        let folderID = UUID()
        var old = ShelfItem.fixture(
            id: itemID,
            originalFileName: "old.cbz",
            sourceKind: .archive,
            readerKind: .imagePages,
            activeSourceID: sourceID,
            manifestRevision: 1,
            indexStatus: .ready
        )
        old.status = .unavailable
        old.rename(to: "Custom Name")
        old.move(to: folderID)
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: .archive,
            bookmarkData: Data("old".utf8),
            secretReference: nil,
            displayLocation: "old.cbz",
            managedRelativePath: nil,
            relativeOutputPath: nil,
            archiveAccessMode: .direct,
            availability: .unavailable,
            createdAt: .now,
            updatedAt: .now
        )
        let manifest = PageManifest(
            shelfItemID: itemID,
            sourceID: sourceID,
            revision: 1,
            sourceFingerprint: "old-fingerprint",
            pages: [],
            skippedCount: 0,
            generatedAt: .now
        )
        let repository = ShelfRepositorySpy()
        await repository.save(
            importedContent: ImportedShelfContent(
                item: old,
                source: source,
                manifest: manifest
            )
        )
        let service = RelocationService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let newURL = try fixtureURL("new.cbz")

        let rebound = try await service.rebind(item: old, to: newURL)
        let reboundSource = await repository.source(id: sourceID)
        let reboundManifest = await repository.manifest(shelfItemID: itemID)

        XCTAssertEqual(rebound.id, itemID)
        XCTAssertEqual(rebound.displayName, "Custom Name")
        XCTAssertEqual(rebound.folderID, folderID)
        XCTAssertEqual(rebound.originalFileName, "new.cbz")
        XCTAssertEqual(reboundSource?.displayLocation, "new.cbz")
        XCTAssertEqual(reboundSource?.bookmarkData, Data(newURL.path.utf8))
        XCTAssertEqual(reboundSource?.availability, .available)
        XCTAssertEqual(reboundManifest, manifest)
    }

    func testRebindDoesNotWriteManifestTables() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBShelfRepository(database: database)
        let itemID = UUID()
        let sourceID = UUID()
        var item = ShelfItem.fixture(
            id: itemID,
            originalFileName: "old.cbz",
            sourceKind: .archive,
            readerKind: .imagePages,
            activeSourceID: sourceID,
            manifestRevision: 7,
            indexStatus: .ready
        )
        item.status = .unavailable
        let source = ContentSource(
            id: sourceID,
            shelfItemID: itemID,
            kind: .archive,
            bookmarkData: Data("old".utf8),
            secretReference: nil,
            displayLocation: "old.cbz",
            managedRelativePath: nil,
            relativeOutputPath: nil,
            archiveAccessMode: .direct,
            availability: .unavailable,
            createdAt: .now,
            updatedAt: .now
        )
        let pages = [0, 1].map { pageIndex in
            PageRecord(
                id: "page-\(pageIndex)",
                shelfItemID: itemID,
                sourceID: sourceID,
                pageIndex: pageIndex,
                relativePath: "Chapter 1/\(pageIndex + 1).png",
                chapterPath: "Chapter 1",
                mediaType: .png,
                byteCount: 100,
                pixelWidth: nil,
                pixelHeight: nil,
                sourceLocator: "Chapter 1/\(pageIndex + 1).png",
                modifiedAt: nil,
                checksum: nil
            )
        }
        let manifest = PageManifest(
            shelfItemID: itemID,
            sourceID: sourceID,
            revision: 7,
            sourceFingerprint: "indexed-fingerprint",
            pages: pages,
            skippedCount: 2,
            generatedAt: .now
        )
        try await repository.save(
            importedContent: ImportedShelfContent(
                item: item,
                source: source,
                manifest: manifest
            )
        )
        let persistedManifest = try await repository.manifest(shelfItemID: itemID)
        try await database.writer.write { db in
            try db.create(table: "manifestWriteAudit") { table in
                table.column("operation", .text).notNull()
            }
            for statement in [
                """
                CREATE TRIGGER auditManifestUpdate AFTER UPDATE ON pageManifest
                BEGIN INSERT INTO manifestWriteAudit VALUES ('manifest-update'); END
                """,
                """
                CREATE TRIGGER auditPageDelete AFTER DELETE ON pageRecord
                BEGIN INSERT INTO manifestWriteAudit VALUES ('page-delete'); END
                """,
                """
                CREATE TRIGGER auditPageInsert AFTER INSERT ON pageRecord
                BEGIN INSERT INTO manifestWriteAudit VALUES ('page-insert'); END
                """
            ] {
                try db.execute(sql: statement)
            }
        }
        let service = RelocationService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub()
        )
        let newURL = try fixtureURL("new.cbz")

        _ = try await service.rebind(item: item, to: newURL)

        let reboundItem = try await repository.item(id: itemID)
        let reboundSource = try await repository.source(id: sourceID)
        let reboundManifest = try await repository.manifest(shelfItemID: itemID)
        let manifestWriteCount = try await database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM manifestWriteAudit")
        }
        XCTAssertEqual(reboundItem?.status, .available)
        XCTAssertEqual(reboundSource?.availability, .available)
        XCTAssertEqual(reboundManifest, persistedManifest)
        XCTAssertEqual(manifestWriteCount, 0)
    }
}

private final class RelocationScopeManagerSpy: SecurityScopeManaging, @unchecked Sendable {
    enum Event: Equatable {
        case start
        case stop
    }

    var events: [Event] = []

    func start(_ url: URL) -> Bool {
        events.append(.start)
        return true
    }

    func stop(_ url: URL) {
        events.append(.stop)
    }
}
