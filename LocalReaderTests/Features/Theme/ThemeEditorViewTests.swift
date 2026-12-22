import Foundation
import XCTest
@testable import LocalReader

@MainActor
final class ThemeEditorViewTests: XCTestCase {
    func testCreateImportAndSavePersistsOnlyAfterSave() async throws {
        let context = try await makeContext()
        let model = ThemeEditorModel(
            store: context.store,
            assetStore: context.assetStore
        )
        model.name = "我的照片主题"
        model.select(slot: .library)
        let stored = try model.importAsset(from: context.sourceURL)

        let beforeSave = try await context.repository.asset(id: stored.id)
        XCTAssertNil(beforeSave)
        XCTAssertEqual(model.draft.pages[.library]?.assetID, stored.id)

        let saved = try await model.save()

        XCTAssertEqual(saved.name, "我的照片主题")
        let savedAsset = try await context.repository.asset(id: stored.id)
        let savedTheme = try await context.repository.theme(id: saved.id)
        XCTAssertEqual(savedAsset?.id, stored.id)
        XCTAssertEqual(savedTheme?.pages[.library]?.assetID, stored.id)
    }

    func testCancelRestoresDraftAndRemovesPendingAssetWithoutPersistence() async throws {
        let context = try await makeContext()
        let model = ThemeEditorModel(
            store: context.store,
            assetStore: context.assetStore
        )
        model.name = "不会保存"
        let stored = try model.importAsset(from: context.sourceURL)

        model.cancel()

        XCTAssertEqual(model.name, L10n.text("新主题"))
        XCTAssertNil(model.draft.pages[.library]?.assetID)
        let persistedAsset = try await context.repository.asset(id: stored.id)
        XCTAssertNil(persistedAsset)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: try context.assetStore.imageURL(for: stored)
                    .path
            )
        )
    }

    func testSelectingPageSlotChangesOnlyTheActiveDraftPage() async throws {
        let context = try await makeContext()
        let model = ThemeEditorModel(
            store: context.store,
            assetStore: context.assetStore
        )
        model.select(slot: .settings)
        model.updateCurrentPage { page in
            page.isEnabled = true
            page.baseColorHex = "#123456"
        }

        XCTAssertFalse(model.draft.pages[.library]?.isEnabled ?? true)
        XCTAssertEqual(model.draft.pages[.settings]?.baseColorHex, "#123456")
        XCTAssertTrue(model.hasChanges)
    }

    func testCopyCreatesUserThemeAndActiveThemeCannotBeDeleted() async throws {
        let context = try await makeContext()
        let active = context.store.activeTheme
        let copy = try await context.store.copy(
            themeID: active.id,
            name: "默认副本"
        )

        XCTAssertFalse(copy.isBuiltIn)
        XCTAssertFalse(copy.isActive)
        do {
            try await context.store.delete(themeID: active.id)
            XCTFail("active theme should not be deletable")
        } catch {
            XCTAssertEqual(error as? ThemeStoreError, .cannotDeleteActiveTheme)
        }
    }

    func testCopyUsesSourceNameWhenNoCustomNameIsProvided() async throws {
        let context = try await makeContext()
        let copy = try await context.store.copy(
            themeID: context.store.activeTheme.id
        )

        XCTAssertEqual(copy.name, L10n.text("%@ 副本", L10n.text("默认")))
    }

    func testSaveRemovesPendingAssetsThatAreNoLongerReferenced() async throws {
        let context = try await makeContext()
        let model = ThemeEditorModel(
            store: context.store,
            assetStore: context.assetStore
        )
        model.name = "只保留最后一张"
        let first = try model.importAsset(from: context.sourceURL)
        let second = try model.importAsset(from: context.sourceURL)

        _ = try await model.save()

        let firstAsset = try await context.repository.asset(id: first.id)
        let secondAsset = try await context.repository.asset(id: second.id)
        XCTAssertNil(firstAsset)
        XCTAssertNotNil(secondAsset)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: try context.assetStore.imageURL(for: first).path
            )
        )
    }

    private func makeContext() async throws -> TestContext {
        let database = try AppDatabase.inMemory()
        let repository = GRDBThemeRepository(database: database)
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let assetStore = try ThemeAssetStore(rootURL: root)
        let sourceURL = root.appendingPathComponent("photo.png")
        try TestThemeImage.pngData().write(to: sourceURL, options: .atomic)
        let store = ThemeStore(repository: repository, assetStore: assetStore)
        try await store.load()
        return TestContext(
            repository: repository,
            store: store,
            assetStore: assetStore,
            sourceURL: sourceURL
        )
    }
}

private struct TestContext {
    let repository: GRDBThemeRepository
    let store: ThemeStore
    let assetStore: ThemeAssetStore
    let sourceURL: URL
}

private enum TestThemeImage {
    static func pngData() throws -> Data {
        guard let data = Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ) else {
            throw NSError(domain: "ThemeEditorViewTests", code: 1)
        }
        return data
    }
}
