import Foundation
import GRDB

enum RepositoryValidationError: Error, Equatable {
    case sourceOwnershipMismatch
    case activeSourceMismatch
    case manifestOwnershipMismatch
    case pageOwnershipMismatch
    case invalidPageIndex(expected: Int, actual: Int)
    case negativeRevision
    case negativeSkippedCount
    case negativeByteCount
    case invalidManagedRelativePath
}

protocol ShelfRepository: Sendable {
    func save(item: ShelfItem) async throws
    func editBook(id: UUID, name: String, cover: CoverChange) async throws
    func coverData(id: UUID, revision: String) async throws -> Data?
    func saveStatistics(id: UUID, fingerprint: String, statistics: BookStatistics) async throws
    func recordReading(itemID: UUID, progress: ReadingProgress, at date: Date) async throws
    func save(folder: ShelfFolder, adding: Set<UUID>, removing: Set<UUID>) async throws
    func deleteFolder(id: UUID) async throws
    func save(importedContent: ImportedShelfContent) async throws
    func insertArchiveBooks(_ books: [ImportedShelfContent]) async throws
    func saveDirectoryBooks(_ books: [ImportedShelfContent], replacing: UUID?) async throws
    func saveRelocation(item: ShelfItem, source: ContentSource) async throws
    func saveManagedMutation(
        item: ShelfItem,
        source: ContentSource,
        manifest: PageManifest?
    ) async throws
    func markUnavailable(itemID: UUID) async throws
    func applySourceChecks(_ checks: [SourceCheck]) async throws
    func markManagedSourceAvailable(itemID: UUID) async throws
    func item(id: UUID) async throws -> ShelfItem?
    func source(id: UUID) async throws -> ContentSource?
    func managedSources() async throws -> [ContentSource]
    func ignoredManagedSources() async throws -> [ManagedSourcePreference]
    func restoreManagedSource(relativePath: String) async throws
    func manifest(shelfItemID: UUID) async throws -> PageManifest?
    func firstPage(shelfItemID: UUID, sourceID: UUID) async throws -> PageRecord?
    func items() async throws -> [ShelfItem]
    func folders() async throws -> [ShelfFolder]
    func rename(itemID: UUID, displayName: String) async throws
    func move(itemIDs: [UUID], to folderID: UUID?) async throws
    func remove(itemIDs: [UUID]) async throws
}

struct GRDBShelfRepository: ShelfRepository {
    let database: AppDatabase

    func save(item: ShelfItem) async throws {
        try await database.write { db in
            try ShelfItemRecord(item).save(db)
        }
    }

    func editBook(id: UUID, name: String, cover: CoverChange) async throws {
        let key = id.uuidString.lowercased()
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        try await database.write { db in
            guard try ShelfItemRecord.exists(db, key: key) else { throw ShelfCoverError.itemNotFound }
            try db.execute(sql: "UPDATE shelfItem SET displayName = ? WHERE id = ?", arguments: [title, key])
            switch cover {
            case .keep: break
            case .reset:
                try db.execute(sql: "DELETE FROM bookCover WHERE itemID = ?", arguments: [key])
            case .replace(let jpeg):
                try db.execute(
                    sql: "INSERT OR REPLACE INTO bookCover (itemID,revision,jpeg) VALUES (?,?,?)",
                    arguments: [key, UUID().uuidString, jpeg]
                )
            }
        }
    }

    func coverData(id: UUID, revision: String) async throws -> Data? {
        try await database.writer.read { db in
            try Data.fetchOne(db, sql: "SELECT jpeg FROM bookCover WHERE itemID = ? AND revision = ?",
                              arguments: [id.uuidString.lowercased(), revision])
        }
    }

    func saveStatistics(id: UUID, fingerprint: String, statistics: BookStatistics) async throws {
        try await database.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO bookStatistic (itemID, fingerprint, pageCount, characterCount)
                SELECT id, fileFingerprint, ?, ? FROM shelfItem WHERE id = ? AND fileFingerprint = ?
                """, arguments: [statistics.pages, statistics.characters, id.uuidString.lowercased(), fingerprint])
        }
    }

    func recordReading(itemID: UUID, progress: ReadingProgress, at date: Date) async throws {
        try await database.write { db in
            try db.execute(
                sql: """
                    UPDATE shelfItem SET lastPageIndex = ?, lastPageCount = ?, lastOpenedAt = ?
                    WHERE id = ?
                    """,
                arguments: [progress.pageIndex, progress.pageCount, date, itemID.uuidString.lowercased()]
            )
        }
    }

    // Indexing can finish after a reader has already turned a page.
    private static func saveMetadata(_ item: ShelfItem, in db: Database) throws {
        var record = ShelfItemRecord(item)
        if let current = try ShelfItemRecord.fetchOne(db, key: record.id) {
            // A scan can finish after an edit. Only a physical rename of an
            // uncustomized title is allowed to change the title here.
            let original = try current.domain().originalTitle
            if current.originalFileName == item.originalFileName ||
                current.displayName != original {
                record.displayName = current.displayName
            }
            if current.lastPageIndex != nil {
                record.lastOpenedAt = current.lastOpenedAt
                record.lastPageIndex = current.lastPageIndex
                record.lastPageCount = current.lastPageCount
            }
        }
        try record.save(db)
    }

    func save(folder: ShelfFolder, adding: Set<UUID> = [], removing: Set<UUID> = []) async throws {
        try await database.write { db in
            let key = folder.id.uuidString.lowercased()
            let others = try String.fetchAll(db, sql: "SELECT name FROM shelfFolder WHERE id <> ?", arguments: [key])
            guard !folder.name.isEmpty, !others.contains(where: {
                $0.localizedCaseInsensitiveCompare(folder.name) == .orderedSame
            }) else { throw CategoryNameError() }
            try ShelfFolderRecord(folder).save(db)
            for id in removing {
                try db.execute(sql: "UPDATE shelfItem SET folderID = NULL WHERE id = ? AND folderID = ?",
                               arguments: [id.uuidString.lowercased(), key])
            }
            for id in adding {
                try db.execute(sql: "UPDATE shelfItem SET folderID = ? WHERE id = ?",
                               arguments: [key, id.uuidString.lowercased()])
            }
        }
    }

    func deleteFolder(id: UUID) async throws {
        try await database.write { db in
            // shelfItem.folderID uses ON DELETE SET NULL. Books and sources are untouched.
            _ = try ShelfFolderRecord.deleteOne(db, key: id.uuidString.lowercased())
        }
    }

    func save(importedContent: ImportedShelfContent) async throws {
        try await save(importedContent, restoring: false)
    }

    func installSamples(using importer: FileImportService, restoring: Bool = false) async throws {
        let installed = try await database.writer.read { db in
            try Set(String.fetchAll(db, sql: "SELECT title FROM installedSample" + (restoring ? " WHERE itemID IS NOT NULL" : "")))
        }
        for book in SampleBook.allCases.reversed() where !installed.contains(book.rawValue) {
            let content = try await importer.sampleContent(book)
            try await save(content, restoring: restoring)
        }
    }

    private func save(_ importedContent: ImportedShelfContent, restoring: Bool) async throws {
        try Self.validate(importedContent)
        try await database.write { db in
            let sample = importedContent.item.sample
            if let sample {
                let sql = "SELECT 1 FROM installedSample WHERE title = ?" + (restoring ? " AND itemID IS NOT NULL" : "")
                guard try Int.fetchOne(db, sql: sql, arguments: [sample.rawValue]) == nil else { return }
            }
            try Self.saveMetadata(importedContent.item, in: db)
            if let sample {
                try db.execute(sql: "INSERT OR REPLACE INTO installedSample(title, itemID) VALUES (?, ?)",
                               arguments: [sample.rawValue, importedContent.item.id.uuidString.lowercased()])
            }
            try Self.writeSource(importedContent, in: db)
        }
    }

    private static func writeSource(_ content: ImportedShelfContent, in db: Database) throws {
        try ContentSourceRecord(content.source).save(db)
        guard let manifest = content.manifest else { return }
        try PageRecordRow.filter(Column("shelfItemID") == manifest.shelfItemID.uuidString.lowercased()).deleteAll(db)
        try PageManifestRecord(manifest).save(db)
        for page in manifest.pages {
            if page.pageIndex.isMultiple(of: 256) { try Task.checkCancellation() }
            try PageRecordRow(page).insert(db)
        }
    }

    func insertArchiveBooks(_ books: [ImportedShelfContent]) async throws {
        try Task.checkCancellation()
        try await database.write { db in
            // Check in the same transaction as the inserts. Two windows may
            // have loaded the same shelf before either started importing.
            var existing = Set(try String.fetchAll(db, sql: "SELECT fileFingerprint FROM shelfItem WHERE fileFingerprint LIKE 'archive:%'"))
            for book in books {
                try Task.checkCancellation()
                try Self.validate(book)
                guard existing.insert(book.item.fileFingerprint).inserted else { continue }
                try ShelfItemRecord(book.item).insert(db)
                try Self.writeSource(book, in: db)
            }
            try Task.checkCancellation()
        }
    }

    func saveDirectoryBooks(_ books: [ImportedShelfContent], replacing oldID: UUID?) async throws {
        for book in books { try Self.validate(book) }
        try Task.checkCancellation()
        try await database.write { db in
            // Write the retained book first to free its previous path and page IDs.
            if let oldID {
                guard let retained = books.first(where: { $0.item.id == oldID }),
                      try ShelfItemRecord.exists(db, key: oldID.uuidString.lowercased())
                else { throw DirectoryImportError.missingSource }
                try ShelfItemRecord(retained.item).update(db)
                try Self.writeSource(retained, in: db)
            }
            for book in books where book.item.id != oldID {
                try Task.checkCancellation()
                try ShelfItemRecord(book.item).insert(db)
                try Self.writeSource(book, in: db)
            }
            try Task.checkCancellation()
        }
    }

    // Old image-directory manifests used the entire relative path as the page
    // name. New manifests keep that path only in sourceLocator. Each transaction
    // is independently restartable and never needs access to the image files.
    func splitLegacyDirectories() async throws {
        let ids = try await database.writer.read { db in
            try String.fetchAll(db, sql: """
                SELECT s.id FROM shelfItem s WHERE s.sourceKind = ? AND EXISTS (
                    SELECT 1 FROM pageRecord p WHERE p.shelfItemID = s.id AND instr(p.relativePath, '/') > 0
                )
                """, arguments: [SourceKind.imageDirectory.rawValue])
        }
        for raw in ids {
            guard let id = UUID(uuidString: raw), let item = try await item(id: id),
                  let sourceID = item.activeSourceID, let source = try await source(id: sourceID),
                  let manifest = try await manifest(shelfItemID: id) else { continue }
            let books = try DirectoryBooks.split(item: item, source: source, manifest: manifest)
            try await saveDirectoryBooks(books.map(\.content), replacing: id)
        }
    }

    func saveRelocation(item: ShelfItem, source: ContentSource) async throws {
        try Self.validate(item: item, source: source)

        try await database.write { db in
            try Self.saveMetadata(item, in: db)
            try ContentSourceRecord(source).save(db)
        }
    }

    func saveManagedMutation(
        item: ShelfItem,
        source: ContentSource,
        manifest: PageManifest?
    ) async throws {
        _ = try Self.validateManagedSource(source, belongsTo: item)
        let content = ImportedShelfContent(
            item: item,
            source: source,
            manifest: manifest
        )
        try Self.validate(content)

        try await database.write { db in
            try Self.saveMetadata(item, in: db)
            try ContentSourceRecord(source).save(db)
            guard let manifest else { return }

            let key = item.id.uuidString.lowercased()
            try PageRecordRow
                .filter(Column("shelfItemID") == key)
                .deleteAll(db)
            try PageManifestRecord(manifest).save(db)
            for page in manifest.pages {
                try PageRecordRow(page).insert(db)
            }
        }
    }

    func applySourceChecks(_ checks: [SourceCheck]) async throws {
        guard !checks.isEmpty else { return }
        try await database.write { db in
            for check in checks {
                try Task.checkCancellation()
                let id = check.item.id.uuidString.lowercased()
                // Read the current row inside the transaction. A reader may have saved
                // progress or edited the title while the file provider was responding.
                guard var item = try ShelfItemRecord.fetchOne(db, key: id)?.domain(),
                      item.bookmarkData == check.item.bookmarkData,
                      item.activeSourceID == check.item.activeSourceID,
                      let sourceID = item.activeSourceID,
                      var source = try ContentSourceRecord.fetchOne(db, key: sourceID.uuidString.lowercased())?.domain(),
                      source.shelfItemID == item.id, source.managedRelativePath == nil else { continue }
                if check.missing {
                    item.status = .unavailable
                    source.availability = .unavailable
                } else if let bookmark = check.bookmark {
                    let keepTitle = item.displayName != item.originalTitle
                    item.rebindSource(originalFileName: check.newName ?? item.originalFileName,
                                      bookmarkData: bookmark, fingerprint: item.fileFingerprint)
                    if !keepTitle, check.newName != nil { item.displayName = item.originalTitle }
                    source.bookmarkData = bookmark
                    source.availability = .available
                    if let name = check.newName {
                        let parent = (source.displayLocation as NSString).deletingLastPathComponent
                        source.displayLocation = parent.isEmpty ? name : parent + "/" + name
                    }
                }
                source.updatedAt = .now
                try ShelfItemRecord(item).update(db)
                try ContentSourceRecord(source).update(db)
            }
        }
    }

    func markUnavailable(itemID: UUID) async throws {
        try await database.write { db in
            let key = itemID.uuidString.lowercased()
            guard let itemRecord = try ShelfItemRecord.fetchOne(db, key: key) else {
                return
            }
            var item = try itemRecord.domain()
            item.status = .unavailable
            try ShelfItemRecord(item).save(db)

            guard let sourceID = item.activeSourceID,
                  let sourceRecord = try ContentSourceRecord.fetchOne(
                      db,
                      key: sourceID.uuidString.lowercased()
                  )
            else {
                return
            }
            var source = try sourceRecord.domain()
            try Self.validate(item: item, source: source)
            source.availability = .unavailable
            source.updatedAt = .now
            try ContentSourceRecord(source).save(db)
        }
    }

    func markManagedSourceAvailable(itemID: UUID) async throws {
        try await database.write { db in
            let key = itemID.uuidString.lowercased()
            guard let itemRecord = try ShelfItemRecord.fetchOne(db, key: key),
                  let sourceRecord = try ContentSourceRecord
                      .filter(Column("shelfItemID") == key)
                      .filter(Column("managedRelativePath") != nil)
                      .order(Column("createdAt").desc, Column("id"))
                      .fetchOne(db)
            else {
                return
            }
            var item = try itemRecord.domain()
            var source = try sourceRecord.domain()
            _ = try Self.validateManagedSource(source, belongsTo: item)
            item.status = .available
            source.availability = .available
            source.updatedAt = .now
            try ShelfItemRecord(item).save(db)
            try ContentSourceRecord(source).save(db)
        }
    }

    // Do not fetch image blobs or enumerate pages while building the shelf.
    private static let projection = """
        SELECT s.*, c.revision AS coverRevision, COALESCE(m.pageCount, b.pageCount) AS totalPages,
               b.characterCount, cs.displayLocation AS directoryPath
        FROM shelfItem s
        LEFT JOIN contentSource cs ON cs.id = s.activeSourceID AND cs.managedRelativePath IS NULL AND (cs.kind = 'imageDirectory' OR instr(cs.displayLocation, '/') > 0)
        LEFT JOIN pageManifest m ON m.shelfItemID = s.id AND m.sourceID = s.activeSourceID
        LEFT JOIN bookCover c ON c.itemID = s.id
        LEFT JOIN bookStatistic b ON b.itemID = s.id AND b.fingerprint = s.fileFingerprint
        """

    private static func projectedItem(_ row: Row) throws -> ShelfItem {
        var item = try ShelfItemRecord(row: row).domain()
        item.directoryPath = row["directoryPath"]
        item.coverRevision = row["coverRevision"]
        if let link = item.archiveLink {
            item.totalPages = link.pages > 0 ? link.pages : item.readingProgress?.pageCount
        } else {
            item.totalPages = row["totalPages"]
        }
        item.characterCount = row["characterCount"]
        if let pages = item.totalPages, let progress = item.readingProgress {
            item.readingProgress = ReadingProgress(pageIndex: progress.pageIndex, pageCount: pages)
        }
        return item
    }

    func item(id: UUID) async throws -> ShelfItem? {
        try await database.writer.read { db in
            try Row.fetchOne(db, sql: Self.projection + " WHERE s.id = ?",
                             arguments: [id.uuidString.lowercased()]).map(Self.projectedItem)
        }
    }

    func source(id: UUID) async throws -> ContentSource? {
        try await database.writer.read { db in
            try ContentSourceRecord
                .fetchOne(db, key: id.uuidString.lowercased())?
                .domain()
        }
    }

    func managedSources() async throws -> [ContentSource] {
        try await database.writer.read { db in
            try ContentSourceRecord
                .filter(Column("managedRelativePath") != nil)
                .order(Column("createdAt"), Column("id"))
                .fetchAll(db)
                .map { try $0.domain() }
        }
    }

    func ignoredManagedSources() async throws -> [ManagedSourcePreference] {
        try await database.writer.read { db in
            try ManagedSourcePreferenceRecord
                .order(Column("ignoredAt").desc, Column("relativePath"))
                .fetchAll(db)
                .map { try $0.domain() }
        }
    }

    func restoreManagedSource(relativePath: String) async throws {
        let path: ManagedRelativePath
        do {
            path = try ManagedRelativePath(relativePath)
        } catch {
            throw RepositoryValidationError.invalidManagedRelativePath
        }
        try await database.write { db in
            _ = try ManagedSourcePreferenceRecord.deleteOne(db, key: path.value)
        }
    }

    func firstPage(shelfItemID: UUID, sourceID: UUID) async throws -> PageRecord? {
        try await database.writer.read { db in
            try PageRecordRow
                .filter(Column("shelfItemID") == shelfItemID.uuidString.lowercased())
                .filter(Column("sourceID") == sourceID.uuidString.lowercased())
                .filter(Column("pageIndex") == 0)
                .fetchOne(db)?.domain()
        }
    }

    func manifest(shelfItemID: UUID) async throws -> PageManifest? {
        try await database.writer.read { db in
            let key = shelfItemID.uuidString.lowercased()
            guard let record = try PageManifestRecord.fetchOne(db, key: key) else {
                return nil
            }
            let pages = try PageRecordRow
                .filter(Column("shelfItemID") == key)
                .order(Column("pageIndex"))
                .fetchAll(db)
                .map { try $0.domain() }
            return try record.domain(pages: pages)
        }
    }

    func items() async throws -> [ShelfItem] {
        try await database.writer.read { db in
            try Row.fetchAll(db, sql: Self.projection + " ORDER BY s.createdAt DESC, s.id")
                .map(Self.projectedItem)
        }
    }

    func folders() async throws -> [ShelfFolder] {
        try await database.writer.read { db in
            try ShelfFolderRecord
                .order(Column("sortOrder"), Column("createdAt"))
                .fetchAll(db)
                .map { try $0.domain() }
        }
    }

    func rename(itemID: UUID, displayName: String) async throws {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        try await database.write { db in
            try db.execute(
                sql: "UPDATE shelfItem SET displayName = ? WHERE id = ?",
                arguments: [trimmed, itemID.uuidString.lowercased()]
            )
        }
    }

    func move(itemIDs: [UUID], to folderID: UUID?) async throws {
        let destination = folderID?.uuidString.lowercased()
        try await database.write { db in
            for id in itemIDs {
                try db.execute(
                    sql: "UPDATE shelfItem SET folderID = ? WHERE id = ?",
                    arguments: [destination, id.uuidString.lowercased()]
                )
            }
        }
    }

    func remove(itemIDs: [UUID]) async throws {
        try await database.write { db in
            for id in itemIDs {
                let key = id.uuidString.lowercased()
                guard let itemRecord = try ShelfItemRecord.fetchOne(db, key: key) else {
                    continue
                }
                let item = try itemRecord.domain()
                let managedSourceRecords = try ContentSourceRecord
                    .filter(Column("shelfItemID") == key)
                    .filter(Column("managedRelativePath") != nil)
                    .fetchAll(db)
                for sourceRecord in managedSourceRecords {
                    let source = try sourceRecord.domain()
                    let path = try Self.validateManagedSource(source, belongsTo: item)
                    try ManagedSourcePreferenceRecord(
                        ManagedSourcePreference(
                            relativePath: path.value,
                            state: .ignored,
                            displayName: item.displayName,
                            ignoredAt: .now
                        )
                    ).save(db)
                }
                _ = try ShelfItemRecord.deleteOne(db, key: key)
            }
        }
    }

    private static func validateManagedSource(
        _ source: ContentSource,
        belongsTo item: ShelfItem
    ) throws -> ManagedRelativePath {
        guard source.shelfItemID == item.id else {
            throw RepositoryValidationError.sourceOwnershipMismatch
        }
        guard let relativePath = source.managedRelativePath,
              let path = try? ManagedRelativePath(relativePath),
              path.value == relativePath
        else {
            throw RepositoryValidationError.invalidManagedRelativePath
        }
        return path
    }

    private static func validate(_ importedContent: ImportedShelfContent) throws {
        let item = importedContent.item
        let source = importedContent.source
        try validate(item: item, source: source)
        guard let manifest = importedContent.manifest else { return }
        guard manifest.shelfItemID == item.id,
              manifest.sourceID == source.id
        else {
            throw RepositoryValidationError.manifestOwnershipMismatch
        }
        guard manifest.revision >= 0 else {
            throw RepositoryValidationError.negativeRevision
        }
        guard manifest.skippedCount >= 0 else {
            throw RepositoryValidationError.negativeSkippedCount
        }

        for (expectedIndex, page) in manifest.pages.enumerated() {
            guard page.shelfItemID == item.id,
                  page.sourceID == source.id
            else {
                throw RepositoryValidationError.pageOwnershipMismatch
            }
            guard page.byteCount >= 0 else {
                throw RepositoryValidationError.negativeByteCount
            }
            guard page.pageIndex == expectedIndex else {
                throw RepositoryValidationError.invalidPageIndex(
                    expected: expectedIndex,
                    actual: page.pageIndex
                )
            }
        }
    }

    private static func validate(item: ShelfItem, source: ContentSource) throws {
        guard source.shelfItemID == item.id else {
            throw RepositoryValidationError.sourceOwnershipMismatch
        }
        guard item.activeSourceID == source.id else {
            throw RepositoryValidationError.activeSourceMismatch
        }
        guard item.manifestRevision >= 0 else {
            throw RepositoryValidationError.negativeRevision
        }
        if let relativePath = source.managedRelativePath {
            guard let path = try? ManagedRelativePath(relativePath),
                  path.value == relativePath
            else {
                throw RepositoryValidationError.invalidManagedRelativePath
            }
        }
    }
}
