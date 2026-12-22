import Foundation
import XCTest
@testable import LocalReader

@MainActor
final class ThemeStoreTests: XCTestCase {
    func testLoadUsesPersistedActiveThemeAndResolvesPageOverrideFirst() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBThemeRepository(database: database)
        var custom = LocalTheme(
            name: "夜间照片",
            isBuiltIn: false,
            isActive: false,
            pages: LocalTheme.defaultPages
        )
        custom.pages[.library] = ThemePageConfiguration(
            isEnabled: true,
            backgroundKind: .solid,
            baseColorHex: "#111111",
            foregroundColorHex: "#FFFFFF"
        )
        try await repository.save(theme: custom)
        try await repository.setActive(themeID: custom.id)

        let store = ThemeStore(repository: repository)
        try await store.load()

        XCTAssertEqual(store.activeTheme.id, custom.id)
        XCTAssertEqual(
            store.resolvedPage(for: custom, slot: .library).baseColorHex,
            "#111111"
        )

        let preview = ThemePageConfiguration(
            isEnabled: true,
            backgroundKind: .solid,
            baseColorHex: "#222222",
            foregroundColorHex: "#FFFFFF"
        )
        let token = store.beginPreview(
            themeID: custom.id,
            slot: .library,
            page: preview
        )

        XCTAssertEqual(
            store.resolvedPage(for: custom, slot: .library).baseColorHex,
            "#222222"
        )
        XCTAssertTrue(store.cancelPreview(token: token))
        XCTAssertEqual(
            store.resolvedPage(for: custom, slot: .library).baseColorHex,
            "#111111"
        )
    }

    func testDisabledBackgroundFallsBackToSafeRenderingParameters() throws {
        let theme = LocalTheme(
            name: "关闭背景",
            isBuiltIn: false,
            isActive: true,
            pages: LocalTheme.defaultPages
        )
        let resolved = ThemeRendering.resolve(
            theme: theme,
            slot: .library,
            overrides: [:],
            assets: [:],
            assetURLProvider: nil
        )

        XCTAssertFalse(resolved.isEnabled)
        XCTAssertEqual(resolved.backgroundKind, .solid)
        XCTAssertNil(resolved.imageURL)
        XCTAssertEqual(resolved.baseColorHex, "#F2F2F7")
    }

    func testMissingAssetFallsBackToSolidWithoutImageURL() throws {
        let page = ThemePageConfiguration(
            isEnabled: true,
            backgroundKind: .image,
            assetID: UUID(),
            baseColorHex: "#101010",
            foregroundColorHex: "#FFFFFF"
        )
        let theme = LocalTheme(
            name: "缺失资源",
            isBuiltIn: false,
            isActive: true,
            pages: [.library: page]
        )

        let resolved = ThemeRendering.resolve(
            theme: theme,
            slot: .library,
            overrides: [:],
            assets: [:],
            assetURLProvider: nil
        )

        XCTAssertTrue(resolved.isEnabled)
        XCTAssertEqual(resolved.backgroundKind, .solid)
        XCTAssertNil(resolved.imageURL)
        XCTAssertEqual(resolved.baseColorHex, "#101010")
    }

    func testStoreFallsBackToDefaultWhenNoActiveThemeExists() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBThemeRepository(database: database)
        let defaultThemeOptional = try await repository.activeTheme()
        let defaultTheme = try XCTUnwrap(defaultThemeOptional)
        let custom = LocalTheme(
            name: "临时主题",
            isBuiltIn: false,
            isActive: true,
            pages: LocalTheme.defaultPages
        )
        try await repository.save(theme: custom)
        try await repository.delete(themeID: defaultTheme.id)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE theme SET isActive = 0")
        }

        let store = ThemeStore(repository: repository)
        try await store.load()

        XCTAssertEqual(store.activeTheme, LocalTheme.defaultTheme)
        XCTAssertEqual(store.themes.count, 2)
        XCTAssertTrue(store.themes.contains { $0.isBuiltIn && $0.isActive })
    }

    func testUpdatingOnePagePreservesOtherPageConfigurations() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBThemeRepository(database: database)
        let theme = LocalTheme(
            name: "三页主题",
            isBuiltIn: false,
            isActive: false,
            pages: [
                .launch: ThemePageConfiguration(
                    isEnabled: true,
                    backgroundKind: .solid,
                    baseColorHex: "#010101"
                ),
                .library: ThemePageConfiguration(
                    isEnabled: true,
                    backgroundKind: .solid,
                    baseColorHex: "#020202"
                ),
                .settings: ThemePageConfiguration(
                    isEnabled: true,
                    backgroundKind: .solid,
                    baseColorHex: "#030303"
                )
            ]
        )
        try await repository.save(theme: theme)

        let replacement = ThemePageConfiguration(
            isEnabled: true,
            backgroundKind: .solid,
            baseColorHex: "#AAAAAA"
        )
        try await repository.update(
            page: replacement,
            slot: .library,
            themeID: theme.id
        )

        let loadedOptional = try await repository.theme(id: theme.id)
        let loaded = try XCTUnwrap(loadedOptional)
        XCTAssertEqual(loaded.pages[.launch]?.baseColorHex, "#010101")
        XCTAssertEqual(loaded.pages[.library]?.baseColorHex, "#AAAAAA")
        XCTAssertEqual(loaded.pages[.settings]?.baseColorHex, "#030303")
    }

    func testStalePreviewTokenCannotCancelNewerPreview() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBThemeRepository(database: database)
        let themeOptional = try await repository.activeTheme()
        let theme = try XCTUnwrap(themeOptional)
        let store = ThemeStore(repository: repository)
        try await store.load()

        let first = store.beginPreview(
            themeID: theme.id,
            slot: .library,
            page: ThemePageConfiguration(baseColorHex: "#111111")
        )
        _ = store.beginPreview(
            themeID: theme.id,
            slot: .library,
            page: ThemePageConfiguration(baseColorHex: "#222222")
        )

        XCTAssertFalse(store.cancelPreview(token: first))
        XCTAssertEqual(
            store.resolvedPage(for: theme, slot: .library).baseColorHex,
            "#222222"
        )
    }
}
