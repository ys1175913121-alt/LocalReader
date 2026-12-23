import PLzmaSDK
import XCTest
@testable import LocalReader

final class ArchiveSessionTests: XCTestCase {
    @MainActor
    func testOnlyOneDestinationAndLateDismissalCannotCloseReader() {
        var router = LibraryRouter(showDesk: true)
        router.present(.settings)
        router.open(.archive(SevenZipSelection(sets: [])))
        XCTAssertNil(router.cover)
        router.sheet = nil
        router.open(.archive(SevenZipSelection(sets: [])))
        router.sheet = nil
        router.present(.pick)
        XCTAssertNotNil(router.cover)
        XCTAssertNil(router.sheet)
        router.cover = nil
        XCTAssertTrue(router.idle)
        XCTAssertTrue(router.showDesk)
    }

    @MainActor
    func testPaperColorsCanBeResolvedDuringBackgroundRendering() async {
        let ink = UIColor(WelcomePaper.ink)
        let surface = UIColor(WelcomePaper.surface)
        let readable = await Task.detached {
            let day = UITraitCollection(userInterfaceStyle: .light)
            let night = UITraitCollection(userInterfaceStyle: .dark)
            return ink.resolvedColor(with: day) != ink.resolvedColor(with: night)
                && surface.resolvedColor(with: day) != surface.resolvedColor(with: night)
        }.value
        XCTAssertTrue(readable)
    }

    func testAppearanceDefaultAndNightInk() {
        XCTAssertEqual(PaperAppearance.paper.scheme, .light)
        XCTAssertNil(PaperAppearance.system.scheme)
        XCTAssertEqual(PaperAppearance.night.scheme, .dark)
        let day = TextPagination.styled("Test", fontSize: 20)
        let night = TextPagination.styled("Test", fontSize: 20, night: true)
        XCTAssertNotEqual(day.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
                          night.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor)
    }

    func testSolidForwardReadsReuseOneDecoderAndRewindReopens() throws {
        let url = try fixtureURL("reader.7z")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let output = try OutStream()
        let encoder = try PLzmaSDK.Encoder(stream: output, fileType: .sevenZ, method: .LZMA2)
        for i in 0..<64 {
            try encoder.add(stream: InStream(dataCopy: Data([UInt8(i)])), archivePath: PLzmaSDK.Path(String(format: "%03d.png", i)))
        }
        XCTAssertTrue(try encoder.open())
        XCTAssertTrue(try encoder.compress())
        try output.copyContent().write(to: url)
        let window = SolidPageWindow()
        func check(_ i: Int) throws {
            var bytes = Data()
            try window.stream(String(format: "%03d.png", i), url: url) { bytes.append($0) }
            XCTAssertEqual(bytes, Data([UInt8(i)]))
        }
        for i in 0..<64 { try check(i) }
        XCTAssertEqual(window.scanCount, 1)
        try check(0)
        try check(3)
        try check(2)
        try check(1)
        try check(40)
        XCTAssertEqual(window.scanCount, 2)
    }

    @MainActor
    func testZIPPageSelectionAndShelfResumeAfterReload() async throws {
        let image = try fixtureURL("page.png")
        defer { try? FileManager.default.removeItem(at: image.deletingLastPathComponent()) }
        try writeTestPNG(to: image)
        let data = try Data(contentsOf: image)
        let url = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("book/10.png", data), ("book/2.png", Data([0])), ("book/1.png", data), ("other/bad.pdf", Data([0]))
        ])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let source = SevenZipSource(first: url, grants: [url])
        let list = try await source.preview(password: "")
        XCTAssertEqual(list.books.map(\.title), ["book", "other/bad"])
        let book = try XCTUnwrap(list.books.first)
        let result = try await list.read(book, isPrivate: true, progress: ArchiveProgress())
        XCTAssertNil(result.directory)
        XCTAssertTrue(result.images.isEmpty)
        let session = try XCTUnwrap(result.sessions.first)
        let pages = session.manifest.pages
        XCTAssertEqual(pages.count, 3)
        let size = CGSize(width: 200, height: 200)
        _ = try await result.loader.loadPage(rootURL: session.sourceURL, page: pages[2], targetPixelSize: size)
        do {
            _ = try await result.loader.loadPage(rootURL: session.sourceURL, page: pages[1], targetPixelSize: size)
            XCTFail("Invalid image must be rejected when requested")
        } catch { XCTAssertTrue(error is DirectoryImageLoadingError) }

        let repo = GRDBShelfRepository(database: try .inMemory())
        let store = LibraryStore(repository: repo)
        _ = try await store.importArchive(source, password: "", progress: ArchiveProgress())
        XCTAssertEqual(store.items.count, 2)
        let entry = try XCTUnwrap(store.items.first { $0.displayName == book.title })
        _ = try await store.importArchive(source, password: "", progress: ArchiveProgress())
        XCTAssertEqual(store.items.count, 2)
        XCTAssertTrue(store.items.contains { $0.id == entry.id })
        store.recordReading(itemID: entry.id, progress: try XCTUnwrap(ReadingProgress(pageIndex: 2, pageCount: 3)))
        await store.flushReadingProgress()
        let reload = LibraryStore(repository: repo)
        try await reload.load()
        let saved = try XCTUnwrap(reload.items.first { $0.id == entry.id })
        XCTAssertEqual(saved.totalPages, 3)
        XCTAssertEqual(saved.readingProgress?.pageIndex, 2)
        let link = try XCTUnwrap(saved.archiveLink)
        let reopened = try await link.resolve().preview(password: "")
        XCTAssertTrue(reopened.books.contains(where: link.matches))
        try await reload.remove(itemIDs: [entry.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testFolderGrantedSplitBookmarkSurvivesReload() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = SevenZipSource(first: folder.appendingPathComponent("sample.7z.001"), grants: [folder], lastKnownPart: 3)
        let coder = BookmarkCoderStub(resolvedURL: folder)
        let book = SevenZipCatalogue.Book(id: 1, title: "vol.2", isPDF: true, bytes: 128, entries: [1])
        let saved = try ArchiveShelfLink.content(source: source, book: book, pages: 8, coder: coder)
        let link = try XCTUnwrap(saved.item.archiveLink)
        let reopened = try link.resolve(coder: coder)
        XCTAssertEqual(reopened.grants, [folder])
        XCTAssertEqual(reopened.first, source.first)
        XCTAssertEqual(reopened.lastKnownPart, 3)
        XCTAssertNil(saved.manifest)
        XCTAssertNil(saved.source.secretReference)
    }
}
