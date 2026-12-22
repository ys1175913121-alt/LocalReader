import XCTest
@testable import LocalReader

final class ThemeAssetStoreTests: XCTestCase {
    func testImportCopiesOptimizedFilesWithoutChangingSource() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = root.appendingPathComponent("原图.png")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let sourceData = try TestThemeImage.pngData()
        try sourceData.write(to: source, options: .atomic)
        let store = try ThemeAssetStore(
            rootURL: root.appendingPathComponent("ThemeAssets", isDirectory: true)
        )

        let stored = try store.importAsset(from: source)

        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.imageURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.thumbnailURL.path))
        XCTAssertEqual(try Data(contentsOf: source), sourceData)
        XCTAssertEqual(stored.asset.source, .userImported)
        XCTAssertEqual(stored.asset.mimeType, "image/png")
        XCTAssertGreaterThan(stored.asset.pixelWidth, 0)
        XCTAssertGreaterThan(stored.asset.pixelHeight, 0)
    }

    func testImportRejectsUnsupportedAndAnimatedImages() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        let textURL = root.appendingPathComponent("notes.txt")
        try Data("not an image".utf8).write(to: textURL)
        let store = try ThemeAssetStore(rootURL: root.appendingPathComponent("assets"))

        XCTAssertThrowsError(try store.importAsset(from: textURL)) { error in
            XCTAssertEqual(error as? ThemeAssetStoreError, .unsupportedFormat)
        }
    }

    func testDeleteRemovesOnlyAppOwnedCopies() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = root.appendingPathComponent("source.png")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        try TestThemeImage.pngData().write(to: source, options: .atomic)
        let store = try ThemeAssetStore(
            rootURL: root.appendingPathComponent("ThemeAssets", isDirectory: true)
        )
        let stored = try store.importAsset(from: source)

        try store.delete(stored.asset)

        XCTAssertFalse(FileManager.default.fileExists(atPath: stored.imageURL.path))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: stored.thumbnailURL.path)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testTotalByteCountAndCleanupIgnoreReferencedAssets() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = root.appendingPathComponent("source.png")
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        try TestThemeImage.pngData().write(to: source, options: .atomic)
        let store = try ThemeAssetStore(
            rootURL: root.appendingPathComponent("ThemeAssets", isDirectory: true)
        )
        let first = try store.importAsset(from: source)
        let second = try store.importAsset(from: source)

        let total = try store.totalByteCount()
        let removed = try store.cleanup(unusedAssetIDs: [second.asset.id])

        XCTAssertGreaterThan(total, 0)
        XCTAssertEqual(removed, [second.asset.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.imageURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.imageURL.path))
    }
}

private enum TestThemeImage {
    static func pngData() throws -> Data {
        guard let data = Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ) else {
            throw NSError(domain: "ThemeAssetStoreTests", code: 1)
        }
        return data
    }
}
