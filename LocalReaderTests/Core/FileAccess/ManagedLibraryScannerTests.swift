import XCTest
@testable import LocalReader

final class ManagedLibraryScannerTests: XCTestCase {
    func testScanReturnsOnlySafeTopLevelFilesAndDirectories() throws {
        let root = try makeTemporaryDirectory()
        let outside = try makeTemporaryDirectory()
        try Data([0x50, 0x4B, 0x03, 0x04]).write(
            to: root.appendingPathComponent("Book.cbz")
        )
        try Data("hidden".utf8).write(
            to: root.appendingPathComponent(".hidden.pdf")
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Album"),
            withIntermediateDirectories: false
        )
        try writeTestPNG(to: root.appendingPathComponent("Album/1.png"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Ignored.bundle"),
            withIntermediateDirectories: false
        )
        try Data("outside".utf8).write(
            to: outside.appendingPathComponent("Outside.pdf")
        )
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Outside.pdf"),
            withDestinationURL: outside.appendingPathComponent("Outside.pdf")
        )

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(candidates.map(\.relativePath), ["Album", "Book.cbz"])
        XCTAssertEqual(candidates.map(\.kind), [.directory, .file])
    }

    func testScanRecursivelyReturnsOnlySupportedFilesWithRelativePaths() throws {
        let root = try makeTemporaryDirectory()
        let book = root.appendingPathComponent("Series/Chapter 2/Book.cbz")
        try FileManager.default.createDirectory(
            at: book.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: book)
        try Data("notes".utf8).write(
            to: root.appendingPathComponent("Series/Chapter 2/notes.doc")
        )

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(candidates.map(\.relativePath), ["Series/Chapter 2/Book.cbz"])
        XCTAssertEqual(candidates.map(\.kind), [.file])
        XCTAssertEqual(candidates.map(\.url), [book])
    }

    func testScanKeepsDirectImagesSeparateFromNestedImageDirectories() throws {
        let root = try makeTemporaryDirectory()
        let album = root.appendingPathComponent("Album")
        try writeTestPNG(to: album.appendingPathComponent("001.png"))
        try writeTestPNG(to: album.appendingPathComponent("Chapter/002.png"))

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(candidates.map(\.relativePath), ["Album", "Album/Chapter"])
        XCTAssertEqual(candidates.map(\.kind), [.directory, .directory])
        XCTAssertEqual(candidates.map(\.url.path), [album.path, album.appendingPathComponent("Chapter").path])
    }

    func testScanKeepsSiblingImageDirectoriesAsSeparateBooks() throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(
            to: root.appendingPathComponent("Library/BookA/001.jpg")
        )
        try writeTestPNG(
            to: root.appendingPathComponent("Library/BookB/001.jpg")
        )

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(
            candidates.map(\.relativePath),
            ["Library/BookA", "Library/BookB"]
        )
        XCTAssertEqual(candidates.map(\.kind), [.directory, .directory])
    }

    func testScanTrustsKnownImageExtensionWithoutInspectingFileContents() throws {
        let root = try makeTemporaryDirectory()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Album"),
            withIntermediateDirectories: false
        )
        try Data([0x50, 0x4B, 0x03, 0x04]).write(
            to: root.appendingPathComponent("Album/001.jpg")
        )

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(candidates.map(\.relativePath), ["Album"])
        XCTAssertEqual(candidates.map(\.kind), [.directory])
    }

    func testScanSniffsImageWhenExtensionIsUnknown() throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(
            to: root.appendingPathComponent("Album/001.unknown")
        )

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(candidates.map(\.relativePath), ["Album"])
        XCTAssertEqual(candidates.map(\.kind), [.directory])
    }

    func testScanDoesNotMergeImageDirectoryIntoBookContainer() throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(
            to: root.appendingPathComponent("Collection/Album/001.png")
        )
        try Data([0x50, 0x4B, 0x03, 0x04]).write(
            to: root.appendingPathComponent("Collection/Book.cbz")
        )

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(
            candidates.map(\.relativePath),
            ["Collection/Album", "Collection/Book.cbz"]
        )
        XCTAssertEqual(candidates.map(\.kind), [.directory, .file])
    }

    func testScanSkipsHiddenPackagesSymlinksAndUnsupportedFiles() throws {
        let root = try makeTemporaryDirectory()
        let outside = try makeTemporaryDirectory()
        let visibleBook = root.appendingPathComponent("Books/Visible.cbz")
        try FileManager.default.createDirectory(
            at: visibleBook.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: visibleBook)
        try Data([0x50, 0x4B, 0x03, 0x04]).write(
            to: root.appendingPathComponent("Books/.Hidden.cbz")
        )
        try Data("notes".utf8).write(
            to: root.appendingPathComponent("Books/notes.doc")
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Books/Ignored.bundle"),
            withIntermediateDirectories: true
        )
        try Data([0x50, 0x4B, 0x03, 0x04]).write(
            to: root.appendingPathComponent("Books/Ignored.bundle/Packaged.cbz")
        )
        let outsideBook = outside.appendingPathComponent("Outside.cbz")
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: outsideBook)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Books/Linked.cbz"),
            withDestinationURL: outsideBook
        )

        let candidates = try ManagedLibraryScanner().scan(rootURL: root)

        XCTAssertEqual(candidates.map(\.relativePath), ["Books/Visible.cbz"])
        XCTAssertEqual(candidates.map(\.kind), [.file])
    }

    func testScanUsesNaturalOrderingWithStableUTF8Fallback() throws {
        let root = try makeTemporaryDirectory()
        for name in ["File10.cbz", "File2.cbz", "file02.cbz"] {
            try Data([0x50, 0x4B, 0x03, 0x04]).write(
                to: root.appendingPathComponent(name)
            )
        }

        let paths = try ManagedLibraryScanner()
            .scan(rootURL: root)
            .map(\.relativePath)

        XCTAssertEqual(paths, ["File2.cbz", "file02.cbz", "File10.cbz"])
    }

    func testScanRejectsNonDirectoryRoot() throws {
        let root = try makeTemporaryDirectory()
        let file = root.appendingPathComponent("Book.cbz")
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: file)

        XCTAssertThrowsError(try ManagedLibraryScanner().scan(rootURL: file))
    }

    func testManagedRelativePathRejectsEntryOutsideRoot() throws {
        let root = try makeTemporaryDirectory()
        let outside = try makeTemporaryDirectory().appendingPathComponent("Book.cbz")
        try Data().write(to: outside)
        let relativePath = outside.path.replacingOccurrences(
            of: root.path + "/",
            with: ""
        )

        XCTAssertThrowsError(try ManagedRelativePath(relativePath))
    }
}

private func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
        at: url,
        withIntermediateDirectories: true
    )
    return url
}
