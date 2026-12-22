import XCTest
@testable import LocalReader

final class DocumentPickerTests: XCTestCase {
    func testFolderGuidanceIsOnlyNeededBeforeFirstSuccessfulImport() {
        XCTAssertEqual(FolderPickerGuidance.shouldPresent(hasCompletedSelection: false),
                       !ProcessInfo.processInfo.isMacCatalystApp)
        XCTAssertFalse(FolderPickerGuidance.shouldPresent(hasCompletedSelection: true))
    }

    func testMixedSelectionKeepsOnlyOutermostFoldersAndUnrelatedFiles() {
        let root = URL(fileURLWithPath: "/tmp/漫画", isDirectory: true)
        let sibling = URL(fileURLWithPath: "/tmp/漫画2", isDirectory: true)
        let pdf = URL(fileURLWithPath: "/tmp/书.pdf", isDirectory: false)
        let selected = ImportSelection([root.appendingPathComponent("1/书.pdf"),
                                        root.appendingPathComponent("1", isDirectory: true),
                                        pdf, root, sibling, root])
        XCTAssertEqual(selected.folders, [root, sibling])
        XCTAssertEqual(selected.files, [pdf])
    }

    func testPickerRecognizesFolderWithoutTrailingSlash() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: false)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(url.hasDirectoryPath)
        XCTAssertEqual(ImportSelection([url]).folders, [url])
    }
}
