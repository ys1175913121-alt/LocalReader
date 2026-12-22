import XCTest
@testable import LocalReader

@MainActor
final class FileGridTests: XCTestCase {
    func testManagedRegularFileActionsUseDiskCommands() {
        let item = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Book.cbz",
            sourceKind: .archive
        )

        let presentation = FileActionPresentation(
            item: item,
            managedRelativePath: "资料/Book.cbz"
        )

        XCTAssertEqual(presentation.renameTitle, L10n.text("重命名文件"))
        XCTAssertTrue(presentation.canMoveManagedFile)
    }

    func testExternalFileAndManagedDirectoryDoNotExposeDiskMoveCommand() {
        let external = ShelfItem.fixture(id: UUID(), originalFileName: "External.pdf")
        let directory = ShelfItem.fixture(
            id: UUID(),
            originalFileName: "Album",
            sourceKind: .imageDirectory
        )

        let externalPresentation = FileActionPresentation(
            item: external,
            managedRelativePath: nil
        )
        let directoryPresentation = FileActionPresentation(
            item: directory,
            managedRelativePath: "Album"
        )

        XCTAssertEqual(externalPresentation.renameTitle, L10n.text("修改显示名称"))
        XCTAssertFalse(externalPresentation.canMoveManagedFile)
        XCTAssertEqual(directoryPresentation.renameTitle, L10n.text("修改显示名称"))
        XCTAssertFalse(directoryPresentation.canMoveManagedFile)
    }

    func testCoverPlaceholderDistinguishesFolderPDFAndArchive() {
        let folder = ShelfCoverPlaceholder.presentation(
            sourceKind: .imageDirectory,
            format: .unknown
        )
        let pdf = ShelfCoverPlaceholder.presentation(
            sourceKind: .localFile,
            format: .pdf
        )
        let archive = ShelfCoverPlaceholder.presentation(
            sourceKind: .archive,
            format: .cbz
        )

        XCTAssertNotEqual(folder.symbolName, pdf.symbolName)
        XCTAssertNotEqual(pdf.symbolName, archive.symbolName)
        XCTAssertEqual(pdf.formatLabel, "PDF")
        XCTAssertEqual(archive.formatLabel, "CBZ")
    }

    func testOpenActionPassesSelectedShelfItemToCallback() {
        let item = ShelfItem.fixture(
            sourceKind: .imageDirectory,
            readerKind: .imagePages
        )
        var openedItem: ShelfItem?
        _ = FileGrid(
            items: [item],
            folders: [],
            coverLoader: ShelfCoverLoader(
                repository: ShelfRepositorySpy(),
                bookmarkCoder: BookmarkCoderStub()
            ),
            onOpen: { openedItem = $0 },
            onRelocate: { _ in },
            onRename: { _ in },
            onMove: { _, _ in },
            onRemove: { _ in }
        )

        FileGrid.dispatchOpen(item) { openedItem = $0 }

        XCTAssertEqual(openedItem, item)
    }

    func testSelectionTapAddsItemWithoutOpeningIt() {
        let item = ShelfItem.fixture(
            sourceKind: .imageDirectory,
            readerKind: .imagePages
        )
        var selectedItemIDs = Set<UUID>()
        var opened = false

        FileGrid.dispatchTap(
            item,
            isSelectionMode: true,
            selectedItemIDs: &selectedItemIDs,
            onOpen: { _ in opened = true }
        )

        XCTAssertEqual(selectedItemIDs, [item.id])
        XCTAssertFalse(opened)
    }

    func testSelectionTapRemovesAlreadySelectedItem() {
        let item = ShelfItem.fixture(
            sourceKind: .imageDirectory,
            readerKind: .imagePages
        )
        var selectedItemIDs = Set([item.id])
        var opened = false

        FileGrid.dispatchTap(
            item,
            isSelectionMode: true,
            selectedItemIDs: &selectedItemIDs,
            onOpen: { _ in opened = true }
        )

        XCTAssertTrue(selectedItemIDs.isEmpty)
        XCTAssertFalse(opened)
    }

    func testLibraryViewAcceptsReaderDependencies() {
        let repository = ShelfRepositorySpy()
        let bookmarkCoder = BookmarkCoderStub()
        let importer = FileImportService(
            repository: repository,
            bookmarkCoder: bookmarkCoder
        )
        let directoryImporter = DirectoryImportService(
            repository: repository,
            bookmarkCoder: bookmarkCoder
        )

        _ = LibraryView(
            store: LibraryStore(repository: repository),
            importer: importer,
            directoryImporter: directoryImporter,
            relocation: RelocationService(
                repository: repository,
                bookmarkCoder: bookmarkCoder
            ),
            readerPreparation: ReaderPreparationService(
                repository: repository,
                bookmarkCoder: bookmarkCoder
            ),
            imagePageLoader: DirectoryImagePageLoader(),
            shelfCoverLoader: ShelfCoverLoader(
                repository: repository,
                bookmarkCoder: bookmarkCoder
            )
        )
    }
}
