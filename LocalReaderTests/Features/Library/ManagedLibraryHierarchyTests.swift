import XCTest
@testable import LocalReader

final class ManagedLibraryHierarchyTests: XCTestCase {
    func testBuildGroupsManagedItemsByRelativeParentPathInNaturalOrder() throws {
        let book10 = UUID()
        let album = UUID()
        let book2 = UUID()

        let hierarchy = ManagedLibraryHierarchy(entries: [
            .init(itemID: book10, relativePath: "A/Book10.cbz", isDirectory: false),
            .init(itemID: album, relativePath: "B/Album", isDirectory: true),
            .init(itemID: book2, relativePath: "A/Book2.cbz", isDirectory: false),
        ])

        XCTAssertEqual(hierarchy.root.children.map(\.id), ["A", "B"])
        XCTAssertEqual(hierarchy.root.children[0].itemIDs, [book2, book10])
        XCTAssertEqual(hierarchy.root.children[1].children.map(\.id), ["B/Album"])
        XCTAssertEqual(hierarchy.root.children[1].children[0].itemIDs, [album])
    }

    func testRootPathContainsTopLevelFilesAndFolders() throws {
        let topLevelFile = UUID()
        let topLevelDirectory = UUID()
        let nestedFile = UUID()

        let hierarchy = ManagedLibraryHierarchy(entries: [
            .init(itemID: nestedFile, relativePath: "资料/第 1 章.pdf", isDirectory: false),
            .init(itemID: topLevelDirectory, relativePath: "相册", isDirectory: true),
            .init(itemID: topLevelFile, relativePath: "说明.pdf", isDirectory: false),
        ])

        XCTAssertEqual(hierarchy.root.id, "")
        XCTAssertEqual(hierarchy.root.itemIDs, [topLevelFile])
        XCTAssertEqual(hierarchy.root.children.map(\.id), ["相册", "资料"])
        XCTAssertEqual(hierarchy.root.children[0].itemIDs, [topLevelDirectory])
    }

    func testFolderPathsAreStableAndNaturallyOrdered() throws {
        let hierarchy = ManagedLibraryHierarchy(entries: [
            .init(itemID: UUID(), relativePath: "第 10 卷/Book.cbz", isDirectory: false),
            .init(itemID: UUID(), relativePath: "第 2 卷/Book.cbz", isDirectory: false),
            .init(itemID: UUID(), relativePath: "第 2 卷/第 3 章/Album", isDirectory: true),
        ])

        XCTAssertEqual(
            hierarchy.folderPaths,
            ["第 2 卷", "第 2 卷/第 3 章", "第 2 卷/第 3 章/Album", "第 10 卷"]
        )
    }
}
