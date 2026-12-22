import UIKit
import XCTest
@testable import LocalReader

final class AppMetadataTests: XCTestCase {
    func testDisplayNameUsesNeutralFileLanguage() {
        XCTAssertEqual(AppMetadata.displayName, "本地阅读")
    }

    func testLaunchScreenEnablesFullScreenLayout() {
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen"))
    }

    func testDocumentsDirectoryIsVisibleAndEditableInFiles() {
        XCTAssertEqual(
            Bundle.main.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool,
            true
        )
        XCTAssertEqual(
            Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool,
            true
        )
    }

    @MainActor
    func testAppDeclaresLandscapeSupportForPhoneAndPad() {
        let orientations = Set(
            Bundle.main.object(
                forInfoDictionaryKey: "UISupportedInterfaceOrientations"
            ) as? [String] ?? []
        )
        let requiredOrientations = Set([
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight",
        ])

        XCTAssertTrue(requiredOrientations.isSubset(of: orientations))
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(
                orientations.contains("UIInterfaceOrientationPortraitUpsideDown")
            )
        }
    }
}
