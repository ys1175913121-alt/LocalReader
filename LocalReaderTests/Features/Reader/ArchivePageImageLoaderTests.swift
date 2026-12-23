import Foundation
import UIKit
import XCTest
@testable import LocalReader

final class ArchivePageImageLoaderTests: XCTestCase {
    func testLoadsArchivePageByStreamingToDiskCache() async throws {
        let imageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try writeTestPNG(to: imageURL, color: .systemBlue)
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("Chapter 1/001.png", try Data(contentsOf: imageURL))
        ])
        let cacheRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let cache = ArchivePageCache(rootURL: cacheRoot)
        let loader = ArchivePageImageLoader(cache: cache)
        let page = makePage(path: "Chapter 1/001.png")

        let image = try await loader.loadPage(
            rootURL: archiveURL,
            page: page,
            targetPixelSize: CGSize(width: 100, height: 100)
        )

        XCTAssertGreaterThan(image.cgImage.width, 0)
        XCTAssertGreaterThan(image.cgImage.height, 0)
        let cachedFiles = try FileManager.default.contentsOfDirectory(
            at: cacheRoot,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(cachedFiles.count, 1)
    }

    func testRejectsUnsafeArchivePageLocator() async throws {
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("001.png", Data([0x89, 0x50, 0x4E, 0x47]))
        ])
        let loader = ArchivePageImageLoader(
            cache: ArchivePageCache(
                rootURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
            )
        )

        do {
            _ = try await loader.loadPage(
                rootURL: archiveURL,
                page: makePage(path: "../outside.png"),
                targetPixelSize: CGSize(width: 100, height: 100)
            )
            XCTFail("Expected unsafe locator to be rejected")
        } catch {
            XCTAssertEqual(error as? ArchivePageLoadingError, .invalidEntryPath)
        }
    }

    private func makePage(path: String) -> PageRecord {
        PageRecord(
            id: UUID().uuidString,
            shelfItemID: UUID(),
            sourceID: UUID(),
            pageIndex: 0,
            relativePath: path,
            chapterPath: nil,
            mediaType: .png,
            byteCount: 1,
            pixelWidth: nil,
            pixelHeight: nil,
            sourceLocator: path,
            modifiedAt: nil,
            checksum: nil
        )
    }
}

extension ArchivePageImageLoaderTests {
    // Two 1x1 PNGs in reverse chapter order. Stored RAR4, 7zip and gzipped TAR.
    func testComicFormatsImportSortOpenAndDecodeChinesePaths() async throws {
        let fixtures: [([String], String)] = [
            (["rar", "cbr"], "UmFyIRoHAM+QcwAADQAAAAAAAAD+bHQAgC8ARAAAAEQAAAADMzMKcQAAllcUMA8ApIEAAOesrDEw6K+dLzAxLnBuZ4lQTkcNChoKAAAADUlIRFIAAAABAAAAAQgEAAAAtRwMAgAAAAtJREFUeNpjZPgPAAEFAQEnGONmAAAAAElFTkSuQmCCh1F0AIAuAEQAAABEAAAAAzMzCnEAAJZXFDAOAKSBAADnrKwy6K+dLzAxLnBuZ4lQTkcNChoKAAAADUlIRFIAAAABAAAAAQgEAAAAtRwMAgAAAAtJREFUeNpjZPgPAAEFAQEnGONmAAAAAElFTkSuQmCCBLB7AAAHAA=="),
            (["7z", "cb7"], "N3q8ryccAAO74XcxxgAAAAAAAAAhAAAAAAAAAIkxBhMARJQFxHon9vfuiY5QkIizqtVQIJYzd/bA+R3S6X3j6LA0wcEm9qxgZhygXLrtAspRWBWCb0v5vuaTyUFO1ZPne0Gu4aQ3X/s24AAAAIEzB64P0oDrvUDAkNNDxOH56LIAWSk2ijgha9/H6q31PPn64UbvOotf7s1k2Ez9HNZDdQGb8Sw55sRVW2BX48Xu7JbfN7G2t6M9128VFsXBiq3Lfiy2gDX7rRD6putTpls87juCn57RK8xbROBZeayDn3C//+vr6AAXBksBCXsABwsBAAEjAwEBBV0AAIAADICpCgG0AKwAAAA="),
            (["tgz", "tar.gz"], "H4sIAOEXKmsAA3u+Zo2hwYv1c/UDEis8UhNTUov0DQz1CvLSGagHDAwMzExMFEC0uZkpmAYCGG1gYGRioGBoamxoZGJobG5iqGBgaGZubsagUEFFN+AEpcUliUVAp6RklgIRbnXlGampOXjMQfWUArWdSStgZKJQkFiSYfsclg4gsc9lbKCQW5KZm2praG5pbmlkYG5srmdsYm5uYmpkbMZlaq7g4+nkGOTs4RnmqleRWFJSpJecn6uXWFCQk6pXUJRflpqXmJecausY6OmY4WauHZVk5p4Vls5lYqkQDNTkE4lPEyMTQ0vcv9R9bb0RXAMdPsMdoMU7TewglP8NDUzQ8r8psExgUDCgiWvQwAjP/50Bfu68XFKgfMbr6eESBKQZQZiDBUhuleFhAlLcni6OIRW3klN+8DMwsjIyqks8TgPp9XT1c1nnlNA0gM4fBRQCYP43onH1T7j+NzbHqP+NTEfrf3oAI2N4/W9EuPq3MDG1NDAarf6HD0CNd9rYQXr9bwJsZ47W//QAo/X/KBgFo2AUjEwAAO9ZpSkAFAAA"),
        ]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (extensions, bytes) in fixtures {
            for ext in extensions {
                let url = folder.appendingPathComponent("漫画." + ext)
                try XCTUnwrap(Data(base64Encoded: bytes)).write(to: url)
                let coder = BookmarkCoderStub(resolvedURL: url)
                let repo = ShelfRepositorySpy()
                let importer = FileImportService(repository: repo, bookmarkCoder: coder)
                let result = try await importer.open(url: url, mode: .addToShelf)
                let item = try XCTUnwrap(result.shelfItem)
                XCTAssertTrue(item.isComic)
                let session = try await ReaderPreparationService(repository: repo, bookmarkCoder: coder)
                    .prepare(itemID: item.id)
                XCTAssertEqual(session.manifest.pages.map(\.chapterPath), ["第2话", "第10话"], ext)
                let loader = UnifiedImagePageLoader(archiveCache: ArchivePageCache(rootURL: folder))
                for page in session.manifest.pages {
                    let image = try await loader.loadPage(rootURL: url, page: page, targetPixelSize: CGSize(width: 80, height: 80))
                    XCTAssertEqual(image.cgImage.width, 1, ext)
                }
            }
        }
    }
}

extension ArchivePageImageLoaderTests {
    func testCacheEvictsLeastRecentlyReadAcrossRestartsAndClearsOnlyItsDirectory() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let root = parent.appendingPathComponent("ArchivePages")
        let cache = ArchivePageCache(rootURL: root, limit: 12)
        for name in ["old","cold","new"] {
            let tmp = await cache.temporaryURL(for: name)
            try Data(repeating: 0, count: 4).write(to: tmp)
            let url = try await cache.promote(temporaryURL: tmp, for: name)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: name == "new" ? 100 : 10)], ofItemAtPath: url.path)
        }
        _ = await cache.cachedURL(for: "old")
        let reopened = ArchivePageCache(rootURL: root, limit: 12)
        let tmp = await reopened.temporaryURL(for: "fourth")
        try Data(repeating: 1, count: 4).write(to: tmp)
        _ = try await reopened.promote(temporaryURL: tmp, for: "fourth")
        let size = await reopened.usage()
        XCTAssertEqual(size, 8)
        let warm = await reopened.cachedURL(for: "old"), cold = await reopened.cachedURL(for: "cold")
        XCTAssertNotNil(warm)
        XCTAssertNil(cold)
        let original = parent.appendingPathComponent("book.cbz")
        try Data([1,2,3]).write(to: original)
        try await reopened.removeAll()
        let after = await reopened.usage()
        XCTAssertEqual(after, 0)
        XCTAssertEqual(try Data(contentsOf: original), Data([1,2,3]))
    }
}
