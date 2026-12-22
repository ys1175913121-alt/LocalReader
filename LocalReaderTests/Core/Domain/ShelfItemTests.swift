import XCTest
@testable import LocalReader

final class ShelfItemTests: XCTestCase {
    func testSourceAndReaderKindsAreIndependent() {
        let sourceID = UUID()
        let item = ShelfItem(
            id: UUID(), bookmarkData: Data(), originalFileName: "Chapter Set",
            displayName: "Chapter Set", fileFingerprint: "chapter-set-fingerprint",
            format: .unknown,
            sourceKind: .imageDirectory, readerKind: .imagePages,
            activeSourceID: sourceID, manifestRevision: 1, indexStatus: .ready,
            folderID: nil, status: .available,
            lastOpenedAt: nil, createdAt: .now
        )

        XCTAssertEqual(item.sourceKind, .imageDirectory)
        XCTAssertEqual(item.readerKind, .imagePages)
        XCTAssertEqual(item.activeSourceID, sourceID)
        XCTAssertEqual(item.manifestRevision, 1)
        XCTAssertEqual(item.indexStatus, .ready)
    }

    func testDisplayNameDoesNotChangeOriginalName() {
        var item = ShelfItem.fixture(originalFileName: "chapter_004.cbz")
        item.rename(to: "深海列车 04")
        XCTAssertEqual(item.displayName, "深海列车 04")
        XCTAssertEqual(item.originalFileName, "chapter_004.cbz")
    }

    func testFolderMembershipIsZeroOrOneFolder() {
        var item = ShelfItem.fixture()
        let folder = ShelfFolder(name: "收藏", sortOrder: 0)
        item.move(to: folder.id)
        XCTAssertEqual(item.folderID, folder.id)
        item.move(to: nil)
        XCTAssertNil(item.folderID)
    }
}

extension ShelfItem {
    static func fixture(originalFileName: String = "sample.zip") -> ShelfItem {
        ShelfItem(
            id: UUID(), bookmarkData: Data(), originalFileName: originalFileName,
            displayName: originalFileName, fileFingerprint: "fixture",
            format: .unknown, folderID: nil, status: .available,
            lastOpenedAt: nil, createdAt: .now
        )
    }
}
