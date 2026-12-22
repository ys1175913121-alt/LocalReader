import XCTest
@testable import LocalReader

final class NaturalPathSortTests: XCTestCase {
    func testNumbersSortByValueInsteadOfLexically() {
        let input = ["10.jpg", "2.jpg", "1.jpg"]
        XCTAssertEqual(
            input.sorted(using: NaturalPathSort()),
            ["1.jpg", "2.jpg", "10.jpg"]
        )
    }

    func testDirectorySegmentsSortBeforeFileNames() {
        let input = [
            "chapter 10/1.jpg",
            "chapter 2/10.jpg",
            "chapter 2/2.jpg"
        ]
        XCTAssertEqual(
            input.sorted(using: NaturalPathSort()),
            [
                "chapter 2/2.jpg",
                "chapter 2/10.jpg",
                "chapter 10/1.jpg"
            ]
        )
    }
}
