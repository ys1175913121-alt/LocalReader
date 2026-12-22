import XCTest
@testable import LocalReader

final class ThemedSurfaceTests: XCTestCase {
    func testRenderingContextProvidesStablePageSlotsAndFallback() {
        let context = ThemeRenderingContext(
            activeThemeID: UUID(),
            pages: [
                .library: ResolvedThemePage(
                    isEnabled: true,
                    backgroundKind: .solid,
                    imageURL: nil,
                    cropMode: .fill,
                    overlayOpacity: 0.2,
                    brightness: 0,
                    blurRadius: 0,
                    backgroundOpacity: 1,
                    baseColorHex: "#101010",
                    accentColorHex: "#FFFFFF",
                    foregroundColorHex: "#FFFFFF",
                    cardOpacity: 0.8,
                    usesMaterialCards: true
                )
            ]
        )

        XCTAssertEqual(context.page(for: .library).baseColorHex, "#101010")
        XCTAssertEqual(context.page(for: .settings), .fallback)
    }

    func testResolvedReaderThemeIsNotImplicitlyEnabled() {
        let page = ResolvedThemePage.fallback
        XCTAssertFalse(page.isEnabled)
        XCTAssertNil(page.imageURL)
    }
}
