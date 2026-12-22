import Foundation
import GRDB

struct ThemeRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "theme"

    static func databaseDateEncodingStrategy(
        for column: String
    ) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(
        for column: String
    ) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    var id: String
    var name: String
    var isBuiltIn: Bool
    var isActive: Bool
    var createdAt: Date
    var updatedAt: Date

    init(_ theme: LocalTheme) {
        id = theme.id.uuidString.lowercased()
        name = theme.name
        isBuiltIn = theme.isBuiltIn
        isActive = theme.isActive
        createdAt = theme.createdAt
        updatedAt = theme.updatedAt
    }

    func domain(pages: [ThemePageRecord]) throws -> LocalTheme {
        guard let id = UUID(uuidString: id) else {
            throw ThemeRepositoryError.invalidRecord
        }
        let configurations = try Dictionary(
            uniqueKeysWithValues: pages.map { page in
                (try page.slotValue(), try page.configuration())
            }
        )
        let normalizedPages = Dictionary(
            uniqueKeysWithValues: ThemePageSlot.allCases.map { slot in
                (slot, configurations[slot] ?? ThemePageConfiguration())
            }
        )
        return LocalTheme(
            id: id,
            name: name,
            isBuiltIn: isBuiltIn,
            isActive: isActive,
            pages: normalizedPages,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

struct ThemePageRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "themePage"

    static func databaseDateEncodingStrategy(
        for column: String
    ) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(
        for column: String
    ) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    var themeID: String
    var slot: String
    var isEnabled: Bool
    var backgroundKind: String
    var assetID: String?
    var cropMode: String
    var overlayOpacity: Double
    var brightness: Double
    var blurRadius: Double
    var backgroundOpacity: Double
    var baseColorHex: String
    var accentColorHex: String
    var foregroundColorHex: String
    var cardOpacity: Double
    var usesMaterialCards: Bool

    init(theme: LocalTheme, slot: ThemePageSlot) {
        let page = theme.pages[slot] ?? ThemePageConfiguration()
        themeID = theme.id.uuidString.lowercased()
        self.slot = slot.rawValue
        isEnabled = page.isEnabled
        backgroundKind = page.backgroundKind.rawValue
        assetID = page.assetID?.uuidString.lowercased()
        cropMode = page.cropMode.rawValue
        overlayOpacity = page.overlayOpacity
        brightness = page.brightness
        blurRadius = page.blurRadius
        backgroundOpacity = page.backgroundOpacity
        baseColorHex = page.baseColorHex
        accentColorHex = page.accentColorHex
        foregroundColorHex = page.foregroundColorHex
        cardOpacity = page.cardOpacity
        usesMaterialCards = page.usesMaterialCards
    }

    func slotValue() throws -> ThemePageSlot {
        guard let slot = ThemePageSlot(rawValue: slot) else {
            throw ThemeRepositoryError.invalidRecord
        }
        return slot
    }

    func configuration() throws -> ThemePageConfiguration {
        guard let backgroundKind = ThemeBackgroundKind(rawValue: backgroundKind),
              let cropMode = ThemeCropMode(rawValue: cropMode)
        else {
            throw ThemeRepositoryError.invalidRecord
        }
        return ThemePageConfiguration(
            isEnabled: isEnabled,
            backgroundKind: backgroundKind,
            assetID: assetID.flatMap(UUID.init(uuidString:)),
            cropMode: cropMode,
            overlayOpacity: overlayOpacity,
            brightness: brightness,
            blurRadius: blurRadius,
            backgroundOpacity: backgroundOpacity,
            baseColorHex: baseColorHex,
            accentColorHex: accentColorHex,
            foregroundColorHex: foregroundColorHex,
            cardOpacity: cardOpacity,
            usesMaterialCards: usesMaterialCards
        )
    }
}

struct ThemeAssetRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "themeAsset"

    static func databaseDateEncodingStrategy(
        for column: String
    ) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(
        for column: String
    ) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    var id: String
    var fileName: String
    var thumbnailFileName: String
    var source: String
    var mimeType: String
    var pixelWidth: Int
    var pixelHeight: Int
    var byteCount: Int64
    var licenseText: String?
    var createdAt: Date

    init(_ asset: ThemeAsset) {
        id = asset.id.uuidString.lowercased()
        fileName = asset.fileName
        thumbnailFileName = asset.thumbnailFileName
        source = asset.source.rawValue
        mimeType = asset.mimeType
        pixelWidth = asset.pixelWidth
        pixelHeight = asset.pixelHeight
        byteCount = asset.byteCount
        licenseText = asset.licenseText
        createdAt = asset.createdAt
    }

    func domain() throws -> ThemeAsset {
        guard let id = UUID(uuidString: id),
              let source = ThemeAssetSource(rawValue: source)
        else {
            throw ThemeRepositoryError.invalidRecord
        }
        return ThemeAsset(
            id: id,
            fileName: fileName,
            thumbnailFileName: thumbnailFileName,
            source: source,
            mimeType: mimeType,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            byteCount: byteCount,
            licenseText: licenseText,
            createdAt: createdAt
        )
    }
}

struct GRDBThemeRepository: ThemeRepository {
    let database: AppDatabase

    func themes() async throws -> [LocalTheme] {
        try await database.writer.read { db in
            let records = try ThemeRecord
                .order(Column("createdAt"), Column("id"))
                .fetchAll(db)
            let pages = try ThemePageRecord.fetchAll(db)
            let pagesByTheme = Dictionary(grouping: pages, by: \.themeID)
            return try records.map { record in
                try record.domain(pages: pagesByTheme[record.id] ?? [])
            }
        }
    }

    func theme(id: UUID) async throws -> LocalTheme? {
        try await database.writer.read { db in
            guard let record = try ThemeRecord.fetchOne(
                db,
                key: id.uuidString.lowercased()
            ) else {
                return nil
            }
            let pages = try ThemePageRecord
                .filter(Column("themeID") == id.uuidString.lowercased())
                .fetchAll(db)
            return try record.domain(pages: pages)
        }
    }

    func activeTheme() async throws -> LocalTheme? {
        try await database.writer.read { db in
            guard let record = try ThemeRecord
                .filter(Column("isActive") == true)
                .fetchOne(db)
            else {
                return nil
            }
            let pages = try ThemePageRecord
                .filter(Column("themeID") == record.id)
                .fetchAll(db)
            return try record.domain(pages: pages)
        }
    }

    func save(theme: LocalTheme) async throws {
        try await database.writer.write { db in
            if theme.isActive {
                try db.execute(sql: "UPDATE theme SET isActive = 0")
            }
            try ThemeRecord(theme).save(db)
            try ThemePageRecord
                .filter(Column("themeID") == theme.id.uuidString.lowercased())
                .deleteAll(db)
            for slot in ThemePageSlot.allCases {
                try ThemePageRecord(theme: theme, slot: slot).save(db)
            }
        }
    }

    func delete(themeID: UUID) async throws {
        try await database.writer.write { db in
            guard let record = try ThemeRecord.fetchOne(
                db,
                key: themeID.uuidString.lowercased()
            ) else {
                throw ThemeRepositoryError.themeNotFound
            }
            guard !record.isActive else {
                throw ThemeRepositoryError.cannotDeleteActiveTheme
            }
            try ThemeRecord.deleteOne(
                db,
                key: themeID.uuidString.lowercased()
            )
        }
    }

    func setActive(themeID: UUID) async throws {
        try await database.writer.write { db in
            guard try ThemeRecord.fetchOne(
                db,
                key: themeID.uuidString.lowercased()
            ) != nil else {
                throw ThemeRepositoryError.themeNotFound
            }
            try db.execute(sql: "UPDATE theme SET isActive = 0")
            try db.execute(
                sql: "UPDATE theme SET isActive = 1, updatedAt = ? WHERE id = ?",
                arguments: [
                    Date(),
                    themeID.uuidString.lowercased()
                ]
            )
        }
    }

    func update(
        page: ThemePageConfiguration,
        slot: ThemePageSlot,
        themeID: UUID
    ) async throws {
        try await database.writer.write { db in
            guard var theme = try ThemeRecord.fetchOne(
                db,
                key: themeID.uuidString.lowercased()
            ) else {
                throw ThemeRepositoryError.themeNotFound
            }
            let existingPages = try ThemePageRecord
                .filter(Column("themeID") == themeID.uuidString.lowercased())
                .fetchAll(db)
            var pages = LocalTheme.defaultPages
            for existingPage in existingPages {
                guard let existingSlot = try? existingPage.slotValue(),
                      let existingConfiguration = try? existingPage.configuration()
                else {
                    continue
                }
                pages[existingSlot] = existingConfiguration
            }
            pages[slot] = page

            theme.updatedAt = .now
            try theme.update(db)
            try ThemePageRecord
                .filter(Column("themeID") == themeID.uuidString.lowercased())
                .deleteAll(db)
            let localTheme = LocalTheme(
                id: themeID,
                name: theme.name,
                isBuiltIn: theme.isBuiltIn,
                isActive: theme.isActive,
                pages: pages,
                createdAt: theme.createdAt,
                updatedAt: theme.updatedAt
            )
            for slot in ThemePageSlot.allCases {
                try ThemePageRecord(theme: localTheme, slot: slot).save(db)
            }
        }
    }

    func save(asset: ThemeAsset) async throws {
        try await database.writer.write { db in
            try ThemeAssetRecord(asset).save(db)
        }
    }

    func asset(id: UUID) async throws -> ThemeAsset? {
        try await database.writer.read { db in
            try ThemeAssetRecord
                .fetchOne(db, key: id.uuidString.lowercased())?
                .domain()
        }
    }

    func assets() async throws -> [ThemeAsset] {
        try await database.writer.read { db in
            try ThemeAssetRecord
                .order(Column("createdAt"), Column("id"))
                .fetchAll(db)
                .map { try $0.domain() }
        }
    }

    func delete(assetID: UUID) async throws {
        try await database.writer.write { db in
            _ = try ThemeAssetRecord.deleteOne(
                db,
                key: assetID.uuidString.lowercased()
            )
        }
    }
}
