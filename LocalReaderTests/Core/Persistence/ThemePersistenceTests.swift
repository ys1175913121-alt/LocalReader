import GRDB
import XCTest
@testable import LocalReader

final class ThemePersistenceTests: XCTestCase {
    func testDefaultThemeHasAllPageSlotsAndSafeDefaults() throws {
        let theme = LocalTheme.defaultTheme

        XCTAssertEqual(theme.name, "默认")
        XCTAssertTrue(theme.isActive)
        XCTAssertEqual(
            Set(theme.pages.keys),
            Set(ThemePageSlot.allCases)
        )
        for slot in ThemePageSlot.allCases {
            let page = try XCTUnwrap(theme.pages[slot])
            XCTAssertFalse(page.isEnabled)
            XCTAssertEqual(page.backgroundKind, .solid)
            XCTAssertNil(page.assetID)
        }
    }

    func testThemeEnumsRoundTripThroughCodable() throws {
        let page = ThemePageConfiguration(
            isEnabled: true,
            backgroundKind: .licensedAsset,
            assetID: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"),
            cropMode: .fit,
            overlayOpacity: 0.42,
            brightness: -0.1,
            blurRadius: 4,
            backgroundOpacity: 0.88,
            baseColorHex: "#112233",
            accentColorHex: "#AABBCC",
            foregroundColorHex: "#FFFFFF",
            cardOpacity: 0.74,
            usesMaterialCards: true
        )

        let data = try JSONEncoder().encode(page)
        let decoded = try JSONDecoder().decode(
            ThemePageConfiguration.self,
            from: data
        )

        XCTAssertEqual(decoded, page)
    }

    func testMigrationCreatesThemeSchemaAndSeedsDefaultTheme() throws {
        let database = try AppDatabase.inMemory()

        let result = try database.writer.read { db in
            let themeExists = try db.tableExists("theme")
            let pageExists = try db.tableExists("themePage")
            let assetExists = try db.tableExists("themeAsset")
            let themeCount = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM theme"
            )
            let pageCount = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM themePage"
            )
            return (themeExists, pageExists, assetExists, themeCount, pageCount)
        }

        XCTAssertTrue(result.0)
        XCTAssertTrue(result.1)
        XCTAssertTrue(result.2)
        XCTAssertEqual(result.3, 1)
        XCTAssertEqual(result.4, ThemePageSlot.allCases.count)
    }

    func testThemeRepositoryRoundTripsThemeAndAsset() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBThemeRepository(database: database)
        let themeID = UUID()
        let assetID = UUID()
        var theme = LocalTheme(
            id: themeID,
            name: "我的照片",
            isBuiltIn: false,
            isActive: false,
            pages: LocalTheme.defaultPages
        )
        theme.pages[.library] = ThemePageConfiguration(
            isEnabled: true,
            backgroundKind: .image,
            assetID: assetID,
            cropMode: .fill,
            overlayOpacity: 0.5,
            brightness: 0,
            blurRadius: 0,
            backgroundOpacity: 1,
            baseColorHex: "#000000",
            accentColorHex: "#FFFFFF",
            foregroundColorHex: "#FFFFFF",
            cardOpacity: 0.8,
            usesMaterialCards: true
        )
        let asset = ThemeAsset(
            id: assetID,
            fileName: "asset-\(assetID.uuidString).jpg",
            thumbnailFileName: "thumb-\(assetID.uuidString).jpg",
            source: .userImported,
            mimeType: "image/jpeg",
            pixelWidth: 1200,
            pixelHeight: 800,
            byteCount: 1234,
            licenseText: nil,
            createdAt: .now
        )

        try await repository.save(asset: asset)
        try await repository.save(theme: theme)
        let loadedOptional = try await repository.theme(id: themeID)
        let loaded = try XCTUnwrap(loadedOptional)
        let loadedAsset = try await repository.asset(id: assetID)

        XCTAssertEqual(loaded, theme)
        XCTAssertEqual(loadedAsset, asset)
    }
}
