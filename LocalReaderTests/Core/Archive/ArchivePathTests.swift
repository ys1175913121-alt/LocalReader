import XCTest
@testable import LocalReader

final class ArchivePathTests: XCTestCase {
    func testNormalizesSafeRelativePath() throws {
        XCTAssertEqual(
            try ArchivePath("Chapter 2\\001.jpg").value,
            "Chapter 2/001.jpg"
        )
    }

    func testRejectsAbsoluteTraversalEmptyAndNULPaths() {
        for path in ["/1.jpg", "../1.jpg", "a/../../1.jpg", "a//1.jpg", "a\0b.jpg"] {
            XCTAssertThrowsError(try ArchivePath(path))
        }
    }

    func testHiddenAndMetadataComponentsAreNotReadablePages() throws {
        XCTAssertTrue(try ArchivePath("__MACOSX/1.jpg").isMetadata)
        XCTAssertTrue(try ArchivePath(".hidden/1.jpg").isMetadata)
        XCTAssertFalse(try ArchivePath("Chapter 1/1.jpg").isMetadata)
    }
}
