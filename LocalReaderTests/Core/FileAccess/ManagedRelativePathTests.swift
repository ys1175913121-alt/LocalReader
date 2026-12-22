import XCTest
@testable import LocalReader

final class ManagedRelativePathTests: XCTestCase {
    func testAcceptsTopLevelAndNestedPaths() throws {
        XCTAssertEqual(try ManagedRelativePath("Book.cbz").value, "Book.cbz")
        XCTAssertEqual(
            try ManagedRelativePath("Album/Chapter 1").value,
            "Album/Chapter 1"
        )
    }

    func testRejectsEmptyAbsoluteAndTraversalPaths() {
        for value in [
            "",
            "/tmp/book",
            ".",
            "./book",
            "book/./page",
            "..",
            "../book",
            "book/../secret",
            "book//page",
            "book/"
        ] {
            XCTAssertThrowsError(try ManagedRelativePath(value)) { error in
                XCTAssertEqual(error as? ManagedRelativePathError, .invalidPath)
            }
        }
    }
}
