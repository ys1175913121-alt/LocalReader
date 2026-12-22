import Foundation
import GRDB

struct AppDatabase: Sendable {
    let writer: any DatabaseWriter
    var persist: (@Sendable (Database) throws -> Void)? = nil

    // Keep the committed state and its encrypted snapshot on the same serial queue.
    func write(_ updates: @escaping @Sendable (Database) throws -> Void) async throws {
        guard let persist else { return try await writer.write(updates) }
        try await writer.writeWithoutTransaction { db in
            try db.inTransaction {
                try updates(db)
                return .commit
            }
            try persist(db)
        }
    }

    static func inMemory() throws -> AppDatabase {
        let queue = try DatabaseQueue()
        let database = AppDatabase(writer: queue)
        try database.migrate()
        return database
    }

    static func fileBacked(url: URL) throws -> AppDatabase {
        let queue = try DatabaseQueue(path: url.path)
        let database = AppDatabase(writer: queue)
        try database.migrate()
        return database
    }

    func migrate() throws {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1-library") { db in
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
                table.column("folderID", .text).references("shelfFolder", onDelete: .setNull)
                table.column("status", .text).notNull()
                table.column("lastOpenedAt", .datetime)
                table.column("createdAt", .datetime).notNull()
            }
        }
        migrator.registerMigration("v2-content-sources") { db in
            try db.alter(table: "shelfItem") { table in
                table.add(column: "sourceKind", .text)
                    .notNull()
                    .defaults(to: SourceKind.localFile.rawValue)
                table.add(column: "readerKind", .text)
                    .notNull()
                    .defaults(to: ReaderKind.quickLook.rawValue)
                table.add(column: "activeSourceID", .text)
                table.add(column: "manifestRevision", .integer)
                    .notNull()
                    .defaults(to: 0)
                table.add(column: "indexStatus", .text)
                    .notNull()
                    .defaults(to: IndexStatus.idle.rawValue)
            }

            try db.create(table: "contentSource") { table in
                table.column("id", .text).primaryKey()
                table.column("shelfItemID", .text)
                    .notNull()
                    .references("shelfItem", onDelete: .cascade)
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

            try db.create(table: "pageManifest") { table in
                table.column("shelfItemID", .text)
                    .primaryKey()
                    .references("shelfItem", onDelete: .cascade)
                table.column("sourceID", .text)
                    .notNull()
                    .references("contentSource", onDelete: .cascade)
                table.column("revision", .integer).notNull()
                table.column("sourceFingerprint", .text).notNull()
                table.column("pageCount", .integer).notNull()
                table.column("skippedCount", .integer).notNull()
                table.column("generatedAt", .datetime).notNull()
            }

            try db.create(table: "pageRecord") { table in
                table.column("id", .text).primaryKey()
                table.column("shelfItemID", .text)
                    .notNull()
                    .references("shelfItem", onDelete: .cascade)
                table.column("sourceID", .text)
                    .notNull()
                    .references("contentSource", onDelete: .cascade)
                table.column("pageIndex", .integer).notNull()
                table.column("relativePath", .text).notNull()
                table.column("chapterPath", .text)
                table.column("mediaType", .text).notNull()
                table.column("byteCount", .integer).notNull()
                table.column("pixelWidth", .integer)
                table.column("pixelHeight", .integer)
                table.column("sourceLocator", .text).notNull()
                table.column("modifiedAt", .datetime)
                table.column("checksum", .text)
                table.uniqueKey(["shelfItemID", "pageIndex"])
            }

            let archiveFormats: Set<String> = [
                "zip", "cbz", "rar", "cbr", "sevenZip", "cb7", "tar", "cbt",
                "gzip", "bzip2", "xz"
            ]
            let imageFormats: Set<String> = [
                "jpeg", "png", "gif", "webp", "tiff", "bmp", "heif", "avif"
            ]
            let existingItems = try Row.fetchAll(db, sql: "SELECT * FROM shelfItem")
            for row in existingItems {
                let itemID: String = row["id"]
                let format: String = row["format"]
                let bookmarkData: Data = row["bookmarkData"]
                let originalFileName: String = row["originalFileName"]
                let status: String = row["status"]
                let createdAt: Date = row["createdAt"]
                let sourceID = UUID().uuidString.lowercased()
                let isArchive = archiveFormats.contains(format)
                let sourceKind: SourceKind = isArchive ? .archive : .localFile
                let readerKind: ReaderKind
                if isArchive || imageFormats.contains(format) {
                    readerKind = .imagePages
                } else if format == FileFormat.pdf.rawValue {
                    readerKind = .pdf
                } else {
                    readerKind = .quickLook
                }

                try db.execute(
                    sql: """
                    INSERT INTO contentSource
                    (id, shelfItemID, kind, bookmarkData, displayLocation,
                     archiveAccessMode, availability, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        sourceID,
                        itemID,
                        sourceKind.rawValue,
                        bookmarkData,
                        originalFileName,
                        isArchive ? ArchiveAccessMode.direct.rawValue : nil,
                        status == ShelfItemStatus.available.rawValue
                            ? SourceAvailability.available.rawValue
                            : SourceAvailability.unavailable.rawValue,
                        createdAt.timeIntervalSinceReferenceDate,
                        createdAt.timeIntervalSinceReferenceDate
                    ]
                )
                try db.execute(
                    sql: """
                    UPDATE shelfItem
                    SET sourceKind = ?, readerKind = ?, activeSourceID = ?
                    WHERE id = ?
                    """,
                    arguments: [
                        sourceKind.rawValue,
                        readerKind.rawValue,
                        sourceID,
                        itemID
                    ]
                )
            }
        }
        migrator.registerMigration("v3-managed-library") { db in
            try db.alter(table: "contentSource") { table in
                table.add(column: "managedRelativePath", .text)
            }
            try db.execute(sql: """
                CREATE UNIQUE INDEX contentSource_managedRelativePath_unique
                ON contentSource(managedRelativePath)
                WHERE managedRelativePath IS NOT NULL
                """)
            try db.create(table: "managedSourcePreference") { table in
                table.column("relativePath", .text).primaryKey()
                table.column("state", .text).notNull()
                table.column("displayName", .text).notNull()
                table.column("ignoredAt", .datetime).notNull()
            }
        }
        migrator.registerMigration("v4-themes") { db in
            try db.create(table: "themeAsset") { table in
                table.column("id", .text).primaryKey()
                table.column("fileName", .text).notNull()
                table.column("thumbnailFileName", .text).notNull()
                table.column("source", .text).notNull()
                table.column("mimeType", .text).notNull()
                table.column("pixelWidth", .integer).notNull()
                table.column("pixelHeight", .integer).notNull()
                table.column("byteCount", .integer).notNull()
                table.column("licenseText", .text)
                table.column("createdAt", .datetime).notNull()
            }

            try db.create(table: "theme") { table in
                table.column("id", .text).primaryKey()
                table.column("name", .text).notNull()
                table.column("isBuiltIn", .boolean).notNull()
                table.column("isActive", .boolean).notNull()
                table.column("createdAt", .datetime).notNull()
                table.column("updatedAt", .datetime).notNull()
            }
            try db.execute(sql: """
                CREATE UNIQUE INDEX theme_active_unique
                ON theme(isActive)
                WHERE isActive = 1
                """)

            try db.create(table: "themePage") { table in
                table.column("themeID", .text)
                    .notNull()
                    .references("theme", onDelete: .cascade)
                table.column("slot", .text).notNull()
                table.column("isEnabled", .boolean).notNull()
                table.column("backgroundKind", .text).notNull()
                table.column("assetID", .text)
                    .references("themeAsset", onDelete: .setNull)
                table.column("cropMode", .text).notNull()
                table.column("overlayOpacity", .double).notNull()
                table.column("brightness", .double).notNull()
                table.column("blurRadius", .double).notNull()
                table.column("backgroundOpacity", .double).notNull()
                table.column("baseColorHex", .text).notNull()
                table.column("accentColorHex", .text).notNull()
                table.column("foregroundColorHex", .text).notNull()
                table.column("cardOpacity", .double).notNull()
                table.column("usesMaterialCards", .boolean).notNull()
                table.primaryKey(["themeID", "slot"])
            }

            let theme = LocalTheme.defaultTheme
            let timestamp = theme.createdAt.timeIntervalSinceReferenceDate
            try db.execute(
                sql: """
                INSERT INTO theme
                (id, name, isBuiltIn, isActive, createdAt, updatedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    theme.id.uuidString.lowercased(),
                    theme.name,
                    theme.isBuiltIn,
                    theme.isActive,
                    timestamp,
                    timestamp
                ]
            )
            for slot in ThemePageSlot.allCases {
                let page = theme.pages[slot] ?? ThemePageConfiguration()
                try db.execute(
                    sql: """
                    INSERT INTO themePage
                    (themeID, slot, isEnabled, backgroundKind, assetID, cropMode,
                     overlayOpacity, brightness, blurRadius, backgroundOpacity,
                     baseColorHex, accentColorHex, foregroundColorHex,
                     cardOpacity, usesMaterialCards)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        theme.id.uuidString.lowercased(),
                        slot.rawValue,
                        page.isEnabled,
                        page.backgroundKind.rawValue,
                        page.assetID?.uuidString.lowercased(),
                        page.cropMode.rawValue,
                        page.overlayOpacity,
                        page.brightness,
                        page.blurRadius,
                        page.backgroundOpacity,
                        page.baseColorHex,
                        page.accentColorHex,
                        page.foregroundColorHex,
                        page.cardOpacity,
                        page.usesMaterialCards
                    ]
                )
            }
        }
        migrator.registerMigration("v5-reading-progress") { db in
            try db.alter(table: "shelfItem") { table in
                table.add(column: "lastPageIndex", .integer)
                table.add(column: "lastPageCount", .integer)
            }
        }
        migrator.registerMigration("v6-book-details") { db in
            try db.create(table: "bookCover") { t in
                t.column("itemID", .text).primaryKey().references("shelfItem", onDelete: .cascade)
                t.column("revision", .text).notNull()
                t.column("jpeg", .blob).notNull()
            }
            try db.create(table: "bookStatistic") { t in
                t.column("itemID", .text).primaryKey().references("shelfItem", onDelete: .cascade)
                t.column("fingerprint", .text).notNull()
                t.column("pageCount", .integer)
                t.column("characterCount", .integer).notNull()
            }
        }
        migrator.registerMigration("v7-samples") { db in
            // A null itemID means the user removed the sample. Only explicit restore brings it back.
            try db.create(table: "installedSample") { t in
                t.column("title", .text).primaryKey()
                t.column("itemID", .text).references("shelfItem", onDelete: .setNull)
            }
        }
        try migrator.migrate(writer)
    }
}
