import XCTest
@testable import LocalReader

final class BookTextTests: XCTestCase {
    private func epub(href: String = "chapter%202.xhtml") throws -> URL {
        let files = [
            ("META-INF/container.xml", #"<container><rootfiles><rootfile full-path="OPS/package.opf"/></rootfiles></container>"#),
            ("OPS/package.opf", """
            <package><manifest><item id="a" href="chapter1.xhtml"/><item id="b" href="\(href)"/></manifest>
            <spine><itemref idref="b"/><itemref idref="a"/></spine></package>
            """),
            ("OPS/chapter1.xhtml", "<html><body><p>后记。</p></body></html>"),
            ("OPS/chapter 2.xhtml", """
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>不计入</title></head>
            <body><h1>序章</h1><script>不运行</script><p>第一行&nbsp;A</p></body></html>
            """)
        ]
        let zip = try ArchiveFixtureFactory.makeCBZ(entries: files.map { ($0.0, Data($0.1.utf8)) })
        let url = zip.deletingPathExtension().appendingPathExtension("epub")
        try FileManager.default.moveItem(at: zip, to: url)
        return url
    }

    func testEPUBIsNotIndexedAsComicAndRestoresSpineOrder() async throws {
        let url = try epub()
        let repo = ShelfRepositorySpy()
        let coder = BookmarkCoderStub(resolvedURL: url)
        let result = try await FileImportService(repository: repo, bookmarkCoder: coder).open(url: url, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        XCTAssertEqual(item.format, .epub)
        XCTAssertFalse(item.isComic)
        let session = try await ReaderPreparationService(repository: repo, bookmarkCoder: coder).prepare(itemID: item.id)
        let text = try XCTUnwrap(session.content.book)
        XCTAssertEqual(text.chapters.map(\.title), ["序章", L10n.text("第 %@ 节", "2")])
        XCTAssertEqual(text.chapters.last?.body, "后记。")
        XCTAssertEqual(try BookStatistics.read(url: url, format: .epub).characters, 8)
    }

    func testEPUBRejectsRemoteOrOutOfContainerReferences() throws {
        for name in ["../../chapter.xhtml", "https://example.org/book.xhtml", "%2Fchapter.xhtml"] {
            let url = try epub(href: name)
            XCTAssertThrowsError(try BookText.load(url, format: .epub))
        }
    }

    func testTemporaryMarkdownHeadingsAndChineseTextDecoding() async throws {
        let repo = ShelfRepositorySpy()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("测试.md")
        try Data("# 一\n**你好**\n## 二\n再会".utf8).write(to: url)
        let importer = FileImportService(repository: repo, bookmarkCoder: BookmarkCoderStub(resolvedURL: url))
        let session = try await importer.temporarySession(url: url)
        XCTAssertEqual(session.content.book?.chapters.map(\.body), ["一\n你好", "二\n再会"])
        let items = await repo.items()
        XCTAssertTrue(items.isEmpty)
        try Data([0xc4, 0xe3, 0xba, 0xc3]).write(to: url)
        XCTAssertEqual(try BookText.load(url, format: .text).chapters.first?.body, "你好")
    }

    func testLargerFontReflowsWithoutLosingChineseOrEmoji() throws {
        let body = String(repeating: "山间寄来的信 ✉️ 还有海风。\n", count: 65)
        let book = BookText(chapters: [.init(title: "一", body: body)])
        let size = CGSize(width: 300, height: 420)
        let pages = try TextPagination.pages(for: book, size: size, fontSize: 18)
        let large = try TextPagination.pages(for: book, size: size, fontSize: 28)
        XCTAssertGreaterThan(large.count, pages.count)
        let joined = pages.map { (body as NSString).substring(with: NSRange(location: $0.start, length: $0.length)) }.joined()
        XCTAssertEqual(joined, body)
    }

    func testOptionalArchiveSplitKeepsSeparatePageLocatorsAndTitles() async throws {
        let url = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("作品/第10话/01.jpg", Data([1])),
            ("作品/第2话/02.jpg", Data([2])),
            ("作品/第2话/01.jpg", Data([3]))
        ])
        let repo = ShelfRepositorySpy()
        let coder = BookmarkCoderStub(resolvedURL: url)
        try await FileImportService(repository: repo, bookmarkCoder: coder).addArchiveFolders(url: url)
        let books = await repo.items()
        XCTAssertEqual(books.map(\.displayName), ["第2话", "第10话"])
        let first = try XCTUnwrap(books.first)
        let session = try await ReaderPreparationService(repository: repo, bookmarkCoder: coder).prepare(itemID: first.id)
        XCTAssertEqual(session.manifest.pages.map(\.sourceLocator), ["作品/第2话/01.jpg", "作品/第2话/02.jpg"])
        XCTAssertEqual(session.manifest.pages.map(\.pageIndex), [0, 1])
        XCTAssertEqual(first.directoryPath, "fixture.cbz/作品/第2话")
    }
}
