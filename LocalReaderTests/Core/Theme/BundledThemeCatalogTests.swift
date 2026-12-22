import XCTest
@testable import LocalReader

final class BundledThemeCatalogTests: XCTestCase {
    func testDefaultCatalogDoesNotInventUnlicensedAssets() {
        let catalog = BundledThemeCatalog()

        XCTAssertTrue(catalog.entries.isEmpty)
        XCTAssertEqual(catalog.validatedEntries(), [])
    }

    func testCatalogRequiresSourceAndLicenseMetadata() {
        let valid = BundledThemeAsset(
            id: "licensed-night",
            name: "夜色",
            category: "抽象",
            previewResourceName: "licensed-night-preview.jpg",
            imageResourceName: "licensed-night.jpg",
            sourceText: "作者许可协议",
            licenseText: "允许在本地阅读 App 内分发"
        )
        let invalid = BundledThemeAsset(
            id: "missing-license",
            name: "缺少许可",
            category: "抽象",
            previewResourceName: "preview.jpg",
            imageResourceName: "image.jpg",
            sourceText: "",
            licenseText: ""
        )
        let catalog = BundledThemeCatalog(entries: [valid, invalid])

        XCTAssertEqual(catalog.validatedEntries(), [valid])
        XCTAssertEqual(catalog.entry(id: valid.id), valid)
    }
}
