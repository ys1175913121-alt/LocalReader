import XCTest
@testable import LocalReader

final class DocumentPickerTests: XCTestCase {
    func testFolderGuidanceAppearsForEveryExternalFolderRequest() {
        XCTAssertTrue(
            FolderPickerGuidance.shouldPresent(hasCompletedSelection: false)
        )
        XCTAssertTrue(
            FolderPickerGuidance.shouldPresent(hasCompletedSelection: true)
        )
    }

    func testFolderGuidanceIsAcknowledgedOnlyAfterASelection() {
        XCTAssertFalse(
            FolderPickerGuidance.shouldPersistAcknowledgement(for: [])
        )
        XCTAssertTrue(
            FolderPickerGuidance.shouldPersistAcknowledgement(
                for: [URL(fileURLWithPath: "/tmp/Images")]
            )
        )
    }
}
