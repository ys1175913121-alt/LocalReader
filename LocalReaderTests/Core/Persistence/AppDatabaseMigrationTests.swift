import GRDB
import XCTest
@testable import LocalReader

final class AppDatabaseMigrationTests: XCTestCase {
    func testV3MigrationAddsManagedLibrarySchema() throws {
        let queue = try makeV2Database()

        try AppDatabase(writer: queue).migrate()

        let columns = try queue.read { db in
            try db.columns(in: "contentSource")
        }
        let preferenceExists = try queue.read { db in
            try db.tableExists("managedSourcePreference")
        }
        XCTAssertTrue(columns.contains { $0.name == "managedRelativePath" })
        XCTAssertTrue(preferenceExists)
    }

    func testV3MigrationRejectsDuplicateNonNilManagedRelativePaths() throws {
        let queue = try makeV2Database()
        try AppDatabase(writer: queue).migrate()

        try queue.write { db in
            try insertContentSource(
                into: db,
                id: "first",
                managedRelativePath: "Book.cbz"
            )
        }

        XCTAssertThrowsError(
            try queue.write { db in
                try insertContentSource(
                    into: db,
                    id: "second",
                    managedRelativePath: "Book.cbz"
                )
            }
        )
    }

    func testV3MigrationAllowsMultipleNilManagedRelativePaths() throws {
        let queue = try makeV2Database()
        try AppDatabase(writer: queue).migrate()

        try queue.write { db in
            try insertContentSource(into: db, id: "first", managedRelativePath: nil)
            try insertContentSource(into: db, id: "second", managedRelativePath: nil)
        }

        let count = try queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM contentSource")
        }
        XCTAssertEqual(count, 2)
    }

    func testV2MigrationBackfillsExistingArchiveItemWithoutLosingMetadata() throws {
        let queue = try DatabaseQueue()
        let itemID = UUID().uuidString.lowercased()
        let folderID = UUID().uuidString.lowercased()
        let createdAt = Date(timeIntervalSince1970: 1_750_000_000)
        let bookmark = Data("bookmark".utf8)

        try queue.write { db in
            try db.create(table: "grdb_migrations") { table in
                table.column("identifier", .text).primaryKey()
            }
            try db.create(table: "shelfFolder") { table in
                table.column("id", .text).primaryKey()
                table.column("name", .text).notNull()
                table.column("sortOrder", .integer).notNull()
                table.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "shelfItem") { table in
                table.column("id", .text).primaryKey()
                table.column("bookmarkData", .blob).notNull()
                table.column("originalFileName", .text).notNull()
                table.column("displayName", .text).notNull()
                table.column("fileFingerprint", .text).notNull()
                table.column("format", .text).notNull()
                table.column("folderID", .text)
                table.column("status", .text).notNull()
                table.column("lastOpenedAt", .datetime)
                table.column("createdAt", .datetime).notNull()
            }
            try db.execute(
                sql: """
                INSERT INTO shelfFolder (id, name, sortOrder, createdAt)
                VALUES (?, ?, ?, ?)
                """,
                arguments: [folderID, "Favorites", 0, createdAt]
            )
            try db.execute(
                sql: """
                INSERT INTO shelfItem
                (id, bookmarkData, originalFileName, displayName, fileFingerprint,
                 format, folderID, status, lastOpenedAt, createdAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, ?)
                """,
                arguments: [
                    itemID, bookmark, "source.cbz", "Custom Name", "fingerprint",
                    "cbz", folderID, "available", createdAt
                ]
            )
            try db.execute(
                sql: "INSERT INTO grdb_migrations(identifier) VALUES (?)",
                arguments: ["v1-library"]
            )
        }

        let database = AppDatabase(writer: queue)
        try database.migrate()

        let item = try queue.read { db in
            try ShelfItemRecord.fetchOne(db, key: itemID)
        }
        let source = try queue.read { db in
            try ContentSourceRecord.fetchOne(db)
        }
        let sourceCount = try queue.read { db in
            try ContentSourceRecord.fetchCount(db)
        }
        let migratedSource = try XCTUnwrap(source).domain()

        XCTAssertNil(item?.lastPageIndex)
        XCTAssertNil(item?.lastPageCount)
        XCTAssertEqual(item?.originalFileName, "source.cbz")
        XCTAssertEqual(item?.displayName, "Custom Name")
        XCTAssertEqual(item?.folderID, folderID)
        XCTAssertEqual(item?.sourceKind, SourceKind.archive.rawValue)
        XCTAssertEqual(item?.readerKind, ReaderKind.imagePages.rawValue)
        XCTAssertNotNil(item?.activeSourceID)
        XCTAssertEqual(source?.id, item?.activeSourceID)
        XCTAssertEqual(source?.displayLocation, "source.cbz")
        XCTAssertEqual(source?.bookmarkData, bookmark)
        XCTAssertEqual(migratedSource.kind, .archive)
        XCTAssertEqual(migratedSource.archiveAccessMode, .direct)
        XCTAssertEqual(migratedSource.createdAt, createdAt)
        XCTAssertEqual(sourceCount, 1)
    }

    func testV2MigrationMapsLegacyItemStatusToSourceAvailability() throws {
        let queue = try DatabaseQueue()
        let createdAt = Date(timeIntervalSince1970: 1_750_000_000)
        let expectedAvailability: [ShelfItemStatus: SourceAvailability] = [
            .available: .available,
            .unavailable: .unavailable,
            .indexing: .unavailable,
            .failed: .unavailable
        ]

        try queue.write { db in
            try db.create(table: "grdb_migrations") { table in
                table.column("identifier", .text).primaryKey()
            }
            try db.create(table: "shelfFolder") { table in
                table.column("id", .text).primaryKey()
                table.column("name", .text).notNull()
                table.column("sortOrder", .integer).notNull()
                table.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "shelfItem") { table in
                table.column("id", .text).primaryKey()
                table.column("bookmarkData", .blob).notNull()
                table.column("originalFileName", .text).notNull()
                table.column("displayName", .text).notNull()
                table.column("fileFingerprint", .text).notNull()
                table.column("format", .text).notNull()
                table.column("folderID", .text)
                table.column("status", .text).notNull()
                table.column("lastOpenedAt", .datetime)
                table.column("createdAt", .datetime).notNull()
            }
            for status in expectedAvailability.keys {
                try db.execute(
                    sql: """
                    INSERT INTO shelfItem
                    (id, bookmarkData, originalFileName, displayName, fileFingerprint,
                     format, folderID, status, lastOpenedAt, createdAt)
                    VALUES (?, ?, ?, ?, ?, ?, NULL, ?, NULL, ?)
                    """,
                    arguments: [
                        status.rawValue,
                        Data(status.rawValue.utf8),
                        "\(status.rawValue).pdf",
                        status.rawValue,
                        "fingerprint-\(status.rawValue)",
                        FileFormat.pdf.rawValue,
                        status.rawValue,
                        createdAt
                    ]
                )
            }
            try db.execute(
                sql: "INSERT INTO grdb_migrations(identifier) VALUES (?)",
                arguments: ["v1-library"]
            )
        }

        try AppDatabase(writer: queue).migrate()

        let migratedAvailability = try queue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT shelfItem.status AS status, contentSource.availability AS availability
                FROM shelfItem
                JOIN contentSource ON contentSource.id = shelfItem.activeSourceID
                """
            ).reduce(into: [ShelfItemStatus: SourceAvailability]()) { result, row in
                let storedStatus: String = row["status"]
                let storedAvailability: String = row["availability"]
                let status = try XCTUnwrap(ShelfItemStatus(rawValue: storedStatus))
                let availability = try XCTUnwrap(
                    SourceAvailability(rawValue: storedAvailability)
                )
                result[status] = availability
            }
        }

        XCTAssertEqual(migratedAvailability, expectedAvailability)
    }

    private func makeV2Database() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.create(table: "grdb_migrations") { table in
                table.column("identifier", .text).primaryKey()
            }
            // The v2 schema also includes shelfItem, altered by the progress migration.
            try db.create(table: "shelfItem") { table in
                table.column("id", .text).primaryKey()
                table.column("lastOpenedAt", .datetime)
            }
            try db.create(table: "contentSource") { table in
                table.column("id", .text).primaryKey()
                table.column("shelfItemID", .text).notNull()
                table.column("kind", .text).notNull()
                table.column("bookmarkData", .blob)
                table.column("secretReference", .text)
                table.column("displayLocation", .text).notNull()
                table.column("relativeOutputPath", .text)
                table.column("archiveAccessMode", .text)
                table.column("availability", .text).notNull()
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
                table.uniqueKey(["shelfItemID", "id"])
            }
            try db.execute(
                sql: "INSERT INTO grdb_migrations(identifier) VALUES (?), (?)",
                arguments: ["v1-library", "v2-content-sources"]
            )
        }
        return queue
    }

    private func insertContentSource(
        into db: Database,
        id: String,
        managedRelativePath: String?
    ) throws {
        let timestamp = Date(timeIntervalSinceReferenceDate: 1_000)
        try db.execute(
            sql: """
            INSERT INTO contentSource
            (id, shelfItemID, kind, displayLocation, availability,
             createdAt, updatedAt, managedRelativePath)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                id,
                "item-\(id)",
                SourceKind.localFile.rawValue,
                "\(id).pdf",
                SourceAvailability.available.rawValue,
                timestamp,
                timestamp,
                managedRelativePath
            ]
        )
    }
}
