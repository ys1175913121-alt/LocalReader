import XCTest
import PLzmaSDK
@testable import LocalReader

final class SevenZipReadingTests: XCTestCase {
    private func archive(_ entries: [(String, Data)], key: String, headers: Bool = true) throws -> Data {
        let out = try OutStream()
        let encoder = try PLzmaSDK.Encoder(stream: out, fileType: .sevenZ, method: .LZMA2)
        try encoder.setPassword(key)
        try encoder.setShouldEncryptContent(true)
        try encoder.setShouldEncryptHeader(headers)
        try encoder.setCompressionLevel(1)
        for (path, data) in entries {
            try encoder.add(stream: InStream(dataCopy: data), archivePath: PLzmaSDK.Path(path))
        }
        XCTAssertTrue(try encoder.open())
        XCTAssertTrue(try encoder.compress())
        return try out.copyContent()
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testSplitEncryptedPDFsAndOneGrantForParent() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = "测试-" + UUID().uuidString
        let data = try archive([("卷10.pdf", Data(contentsOf: SampleBook.moon.url)),
                                ("卷2.pdf", Data(contentsOf: SampleBook.rain.url))], key: key)
        let part = dir.appendingPathComponent("Test.7z.001")
        let next = dir.appendingPathComponent("Test.7z.002")
        try data.prefix(data.count / 2).write(to: part)
        let source = try XCTUnwrap(SevenZipSource.parts([part]))
        XCTAssertThrowsError(try source.volumes()) { XCTAssertEqual($0 as? SevenZipFailure, .incomplete) }
        try data.dropFirst(data.count / 2).write(to: next)
        let count = try await source.partCount()
        XCTAssertEqual(count, 2)
        XCTAssertEqual(try SevenZipSource.parts([next, part])?.volumes().urls, [part, next])
        let fileSet = try XCTUnwrap(SevenZipSource.folder(dir))
        do {
            _ = try await fileSet.open(password: UUID().uuidString)
            XCTFail("Unexpectedly opened with invalid password")
        } catch { XCTAssertEqual(error as? SevenZipFailure, .unlock) }
        let opened = try await fileSet.open(password: key)
        XCTAssertEqual(opened.sessions.map(\.item.displayName), ["卷2", "卷10"])
        XCTAssertEqual(opened.sessions.last?.item.totalPages, 5)
        XCTAssertTrue(opened.sessions.allSatisfy { $0.isTemporary && $0.content.isPDF && $0.item.bookmarkData.isEmpty })
        let directory = try XCTUnwrap(opened.directory)
        directory.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.url.path))
        XCTAssertEqual(try Data(contentsOf: part) + Data(contentsOf: next), data)
        try Data().write(to: dir.appendingPathComponent("other.pdf"))
        XCTAssertNil(SevenZipSource.folder(dir))
    }

    func testSingleArchiveContentEncryptionAndSeparatedComics() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let image = dir.appendingPathComponent("x.png")
        try writeTestPNG(to: image)
        let bytes = try Data(contentsOf: image)
        let key = UUID().uuidString
        let url = dir.appendingPathComponent("Test.7z")
        let data = try archive([("B/1.png", bytes), ("A/10.png", bytes), ("A/2.png", bytes)], key: key, headers: false)
        try data.write(to: url)
        let source = SevenZipSource(first: url, grants: [url])
        do {
            _ = try await source.open(password: UUID().uuidString)
            XCTFail("Unexpectedly opened with invalid password")
        } catch { XCTAssertEqual(error as? SevenZipFailure, .unlock) }
        let result = try await source.open(password: key)
        XCTAssertEqual(result.sessions.map(\.item.displayName), ["A", "B"])
        XCTAssertEqual(result.sessions.map(\.item.totalPages), [2, 1])
        let directory = try XCTUnwrap(result.directory)
        XCTAssertTrue(result.sessions.allSatisfy { $0.sourceURL.path.hasPrefix(directory.url.path) })
    }
}

extension SevenZipReadingTests {
    func testMultipleSetsAndOtherFilesKeepSeparateFolderGrants() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = try archive([("sample.pdf", Data(contentsOf: SampleBook.moon.url))], key: UUID().uuidString)
        for name in ["卷10", "卷2"] {
            try data.prefix(data.count / 2).write(to: dir.appendingPathComponent(name + ".7z.001"))
            try data.dropFirst(data.count / 2).write(to: dir.appendingPathComponent(name + ".7z.002"))
        }
        XCTAssertFalse(SevenZipSource.scan(dir).mixed)
        try Data().write(to: dir.appendingPathComponent("readme.txt"))
        let scan = SevenZipSource.scan(dir)
        XCTAssertTrue(scan.mixed)
        XCTAssertEqual(scan.sets.map(\.first.lastPathComponent), ["卷2.7z.001", "卷10.7z.001"])
        for set in scan.sets {
            XCTAssertEqual(set.grants, [dir])
            XCTAssertEqual(try set.volumes().urls.count, 2)
        }
        let selected = try XCTUnwrap(SevenZipSource.folder(dir, matching: "卷10.7z.001"))
        XCTAssertEqual(selected.first.lastPathComponent, "卷10.7z.001")
        XCTAssertNil(SevenZipSource.folder(dir, matching: "wrong.7z.001"))
        let other = dir.appendingPathComponent("sub/卷2.7z.001")
        XCTAssertEqual(SevenZipSource.groups([other] + scan.sets.map(\.first)).count, 3)
    }

    func testTruncationDoesNotInventVolumeAndMiddleGapIsSpecific() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = try archive([("sample.pdf", Data(contentsOf: SampleBook.rain.url))], key: UUID().uuidString)
        let first = dir.appendingPathComponent("Book.7z.001")
        let second = dir.appendingPathComponent("Book.7z.002")
        let third = dir.appendingPathComponent("Book.7z.003")
        let mid = data.count / 2
        try data.prefix(mid).write(to: first)
        try data.dropFirst(mid).dropLast(8).write(to: second)
        let source = try XCTUnwrap(SevenZipSource.parts([first]))
        XCTAssertThrowsError(try source.volumes()) { XCTAssertEqual($0 as? SevenZipFailure, .incomplete) }
        try FileManager.default.moveItem(at: second, to: third)
        XCTAssertThrowsError(try source.volumes()) { XCTAssertEqual($0 as? SevenZipFailure, .missing(2)) }
        try FileManager.default.removeItem(at: first)
        XCTAssertThrowsError(try source.volumes()) { XCTAssertEqual($0 as? SevenZipFailure, .missing(1)) }
    }

    private func lockedPDF() throws -> Data {
        let data = NSMutableData()
        let sink = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: 120, height: 120)
        let info = [kCGPDFContextOwnerPassword as String: String(UUID().uuidString.prefix(24)),
                    kCGPDFContextUserPassword as String: String(UUID().uuidString.prefix(24))] as CFDictionary
        let context = try XCTUnwrap(CGContext(consumer: sink, mediaBox: &box, info))
        context.beginPDFPage(nil)
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let check = try XCTUnwrap(CGPDFDocument(provider))
        XCTAssertTrue(check.isEncrypted && !check.isUnlocked)
        return data as Data
    }

    func testMixedPDFFailuresIsolatedInBothModes() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = UUID().uuidString
        let file = dir.appendingPathComponent("mixed.7z")
        let good = try Data(contentsOf: SampleBook.moon.url)
        try archive([("1.pdf", good), ("2.pdf", Data("Invalid".utf8)), ("3.pdf", try lockedPDF())],
                    key: key).write(to: file)
        let source = SevenZipSource(first: file, grants: [file])
        for privacy in [true, false] {
            let result = try await source.open(password: key, isPrivate: privacy)
            XCTAssertEqual(result.sessions.map(\.item.displayName), ["1"])
            XCTAssertEqual(result.skipped.map(\.reason), [.damagedPDF, .lockedPDF])
            XCTAssertEqual(result.skipped.map(\.path), ["2.pdf", "3.pdf"])
            XCTAssertEqual(result.directory == nil, privacy)
            XCTAssertEqual(result.sessions.first?.embeddedPDF != nil, privacy)
            result.directory?.clear()
        }
    }

    func testOnlyBrokenPDFIsNotAPasswordOrVolumeError() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("unreadable.7z")
        let key = UUID().uuidString
        try archive([("bad.pdf", Data("Invalid".utf8))], key: key).write(to: file)
        let source = SevenZipSource(first: file, grants: [file])
        do {
            _ = try await source.open(password: key)
            XCTFail("No readable content")
        } catch { XCTAssertEqual(error as? SevenZipFailure, .damagedPDF) }
    }

    func testPrivateEncryptedVolumesReadPDFAndImagesWithoutTemporaryFiles() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = "  " + UUID().uuidString + "中!  "
        let image = dir.appendingPathComponent("cover.png")
        try writeTestPNG(to: image)
        let bytes = try Data(contentsOf: image)
        let pdf = try Data(contentsOf: SampleBook.rain.url)
        let data = try archive([("sample.pdf", pdf), ("A/2.png", bytes), ("A/10.png", bytes)], key: key)
        let first = dir.appendingPathComponent("Book.7z.001")
        let second = dir.appendingPathComponent("Book.7z.002")
        try data.prefix(data.count / 2).write(to: first)
        try data.dropFirst(data.count / 2).write(to: second)
        let set = try XCTUnwrap(SevenZipSource.parts([first]))
        func tempContents() -> Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: TemporaryArchiveDirectory.root.path)) ?? [])
        }
        let before = tempContents()
        do {
            _ = try await set.open(password: UUID().uuidString, isPrivate: true)
            XCTFail("Wrong password accepted")
        } catch { XCTAssertEqual(error as? SevenZipFailure, .unlock) }
        let result = try await set.open(password: key, isPrivate: true)
        XCTAssertNil(result.directory)
        XCTAssertEqual(result.sessions.count, 2)
        XCTAssertTrue(result.sessions.allSatisfy { !$0.sourceURL.isFileURL })
        let book = try XCTUnwrap(result.sessions.first(where: { $0.content.isPDF }))
        XCTAssertTrue(book.embeddedPDF == pdf)
        let comic = try XCTUnwrap(result.sessions.first(where: { !$0.content.isPDF }))
        XCTAssertEqual(comic.manifest.pages.count, 2)
        for page in comic.manifest.pages {
            let decoded = try await result.loader.loadPage(rootURL: comic.sourceURL, page: page,
                                                          targetPixelSize: CGSize(width: 100, height: 100))
            XCTAssertGreaterThan(decoded.cgImage.width, 0)
        }
        XCTAssertEqual(tempContents(), before)
    }
}

extension SevenZipReadingTests {
    func testPreviewExtractsOnlySelectedBookAndToleratesDamagedSibling() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("set.7z")
        let key = UUID().uuidString
        let good = try Data(contentsOf: SampleBook.moon.url)
        let png = dir.appendingPathComponent("page.png")
        try writeTestPNG(to: png)
        let bytes = try Data(contentsOf: png)
        try archive([("bad.pdf",Data("bad".utf8)), ("good.pdf",good), ("comic/2.png",bytes),
                     ("comic/1.png",bytes)], key: key).write(to: url)
        let source = SevenZipSource(first: url, grants: [url])
        let list = try await source.preview(password: key)
        XCTAssertEqual(list.books.map(\.title), ["bad","comic","good"])
        XCTAssertEqual(list.books.map(\.entries.count), [1,2,1])
        do {
            _ = try await list.read(list.books[0], isPrivate: false, progress: ArchiveProgress())
            XCTFail("Unreadable PDF")
        } catch { XCTAssertEqual(error as? SevenZipFailure, .damagedPDF) }
        let meter = ArchiveProgress()
        let pdf = try await list.read(list.books[2], isPrivate: false, progress: meter)
        XCTAssertEqual(pdf.sessions.count, 1)
        XCTAssertTrue(try Data(contentsOf: pdf.sessions[0].sourceURL) == good)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(pdf.directory).url.path).count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(meter.fraction), 0)
        let comic = try await list.read(list.books[1], isPrivate: true, progress: ArchiveProgress())
        XCTAssertNil(comic.directory)
        XCTAssertEqual(comic.images.count, 2)
        XCTAssertEqual(comic.sessions.first?.item.totalPages, 2)
        XCTAssertEqual(comic.sessions.count, 1)
    }

    func testDamagedStartHeaderRejectedBeforeLengthCheck() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("book.7z.001")
        var bytes = try archive([("sample.pdf", Data(contentsOf: SampleBook.rain.url))], key: UUID().uuidString)
        bytes[12] ^= 0x01
        try bytes.write(to: file)
        let source = try XCTUnwrap(SevenZipSource.parts([file]))
        XCTAssertThrowsError(try source.volumes()) { XCTAssertEqual($0 as? SevenZipFailure, .invalid) }
    }

    func testCancelledSelectionCanRetryWithoutReenteringPassword() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("set.7z")
        let key = UUID().uuidString
        try archive([("sample.pdf", Data(contentsOf: SampleBook.rain.url))], key: key).write(to: file)
        let list = try await SevenZipSource(first: file, grants: [file]).preview(password: key)
        let book = try XCTUnwrap(list.books.first)
        let cancelled = Task {
            try await list.read(book, isPrivate: false, progress: ArchiveProgress())
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("cancel ignored") }
        catch { XCTAssertTrue(error is CancellationError) }
        let retry = try await list.read(book, isPrivate: true, progress: ArchiveProgress())
        XCTAssertEqual(retry.sessions.count, 1)
    }
}

extension SevenZipReadingTests {
    @MainActor
    func testSavedEncryptedBookReopensOnlyWithPassword() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("volumes.7z")
        let key = UUID().uuidString
        let pdf = try Data(contentsOf: SampleBook.moon.url)
        try archive([("a.pdf", pdf), ("b.pdf", pdf)], key: key).write(to: file)
        let source = SevenZipSource(first: file, grants: [file])
        let list = try await source.preview(password: key)
        let book = try XCTUnwrap(list.books.last)
        let repo = GRDBShelfRepository(database: try .inMemory())
        let store = LibraryStore(repository: repo)
        let saved = try await store.pinArchive(source, book: book, pages: 5)
        XCTAssertEqual(saved.format, .pdf)
        XCTAssertNil(saved.bookmarkData.range(of: Data(key.utf8)))
        let link = try XCTUnwrap(saved.archiveLink)
        let reopened = try link.resolve()
        do {
            _ = try await reopened.preview(password: "")
            XCTFail("Expected authentication")
        } catch { XCTAssertEqual(error as? SevenZipFailure, .unlock) }
        let again = try await reopened.preview(password: key)
        let chosen = try XCTUnwrap(again.books.first(where: link.matches))
        XCTAssertEqual(chosen.title, "b")
        let result = try await again.read(chosen, isPrivate: true, progress: ArchiveProgress())
        XCTAssertNil(result.directory)
        XCTAssertEqual(result.sessions.first?.item.totalPages, 5)
    }
}
