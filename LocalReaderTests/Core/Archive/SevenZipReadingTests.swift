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
        XCTAssertThrowsError(try source.volumes()) { XCTAssertEqual($0 as? SevenZipFailure, .missing(2)) }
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
        opened.directory.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: opened.directory.url.path))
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
        XCTAssertTrue(result.sessions.allSatisfy { $0.sourceURL.path.hasPrefix(result.directory.url.path) })
    }
}
