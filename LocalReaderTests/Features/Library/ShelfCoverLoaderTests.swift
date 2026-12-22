import UIKit
import XCTest
@testable import LocalReader

final class ShelfCoverLoaderTests: XCTestCase {
    func testWelcomeArtworkIsBundledAndDecodable() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "ShelfArt", withExtension: "jpg"))
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        XCTAssertEqual(image.width, image.height)
        XCTAssertGreaterThanOrEqual(image.width, 1200)
    }

    func testLoadsFirstPageOfImageDirectory() async throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("2.png"), color: .white)
        try writeTestPNG(to: root.appendingPathComponent("1.png"), color: .black)
        let repository = ShelfRepositorySpy()
        let imported = try await DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: root)
        ).importDirectory(url: root)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: root),
            cache: ShelfCoverCache(countLimit: 8)
        )

        let cover = try await loader.loadCover(
            itemID: imported.item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertGreaterThan(cover.cgImage.width, 0)
        XCTAssertLessThanOrEqual(cover.cgImage.width, 120)
        XCTAssertLessThanOrEqual(cover.cgImage.height, 160)
    }

    func testLoadsCoverForLegacyImageDirectoryReaderKind() async throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("1.png"), color: .white)
        let repository = ShelfRepositorySpy()
        let imported = try await DirectoryImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: root)
        ).importDirectory(url: root)
        var legacyItem = imported.item
        legacyItem.readerKind = .quickLook
        await repository.save(
            importedContent: ImportedShelfContent(
                item: legacyItem,
                source: imported.source,
                manifest: imported.manifest
            )
        )
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: root),
            cache: ShelfCoverCache(countLimit: 8)
        )

        let cover = try await loader.loadCover(
            itemID: legacyItem.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertGreaterThan(cover.cgImage.width, 0)
    }

    func testLoadsLegacySingleImageWithoutStoredManifest() async throws {
        let root = try makeTemporaryDirectory()
        let imageURL = root.appendingPathComponent("Cover.png")
        try writeTestPNG(to: imageURL)
        let repository = ShelfRepositorySpy()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: imageURL)
        ).open(url: imageURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: imageURL),
            cache: ShelfCoverCache(countLimit: 8)
        )

        let cover = try await loader.loadCover(
            itemID: item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertGreaterThan(cover.cgImage.width, 0)
        XCTAssertLessThanOrEqual(cover.cgImage.width, 120)
        XCTAssertLessThanOrEqual(cover.cgImage.height, 160)
    }

    func testRendersFirstPDFPage() async throws {
        let root = try makeTemporaryDirectory()
        let pdfURL = root.appendingPathComponent("Book.pdf")
        try writeTestPDF(to: pdfURL)
        let repository = ShelfRepositorySpy()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: pdfURL)
        ).open(url: pdfURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: pdfURL),
            cache: ShelfCoverCache(countLimit: 8)
        )

        let cover = try await loader.loadCover(
            itemID: item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertGreaterThan(cover.cgImage.width, 0)
        XCTAssertLessThanOrEqual(cover.cgImage.width, 120)
        XCTAssertLessThanOrEqual(cover.cgImage.height, 160)
    }

    func testDamagedRARIsRejectedBeforeSavingAnUnreadableCover() async throws {
        let url = try fixtureURL("Book.rar")
        do {
            _ = try await FileImportService(repository: ShelfRepositorySpy(),
                bookmarkCoder: BookmarkCoderStub(resolvedURL: url)).open(url: url, mode: .addToShelf)
            XCTFail("A damaged archive should not become an unreadable book")
        } catch {
            XCTAssertTrue(error is ComicArchiveError)
        }
    }

    func testLoadsFirstImageFromCBZAsCover() async throws {
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("chapter/002.png", try makePNGData(color: .blue)),
            ("chapter/001.png", try makePNGData(color: .red))
        ])
        let repository = ShelfRepositorySpy()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL)
        ).open(url: archiveURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL),
            cache: ShelfCoverCache(countLimit: 8)
        )

        let cover = try await loader.loadCover(
            itemID: item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertGreaterThan(cover.cgImage.width, 0)
        XCTAssertLessThanOrEqual(cover.cgImage.width, 120)
        XCTAssertLessThanOrEqual(cover.cgImage.height, 160)
        let pixel = try rgbaPixel(from: cover.cgImage)
        XCTAssertGreaterThan(pixel.red, pixel.blue)
    }

    func testSkipsDamagedFirstImageWhenLoadingCBZCover() async throws {
        let validCoverData = try makePNGData(color: .systemBlue)
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("chapter/001.png", Data("damaged image".utf8)),
            ("chapter/002.png", validCoverData)
        ])
        let repository = ShelfRepositorySpy()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL)
        ).open(url: archiveURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL),
            cache: ShelfCoverCache(countLimit: 8)
        )

        let cover = try await loader.loadCover(
            itemID: item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertGreaterThan(cover.cgImage.width, 0)
        XCTAssertLessThanOrEqual(cover.cgImage.width, 120)
        XCTAssertLessThanOrEqual(cover.cgImage.height, 160)
    }

    func testLoadsExtensionlessFirstImageFromCBZAsCover() async throws {
        let archiveURL = try ArchiveFixtureFactory.makeCBZ(entries: [
            ("chapter/001", try makePNGData(color: .green)),
            ("chapter/002.png", try makePNGData(color: .blue))
        ])
        let repository = ShelfRepositorySpy()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL)
        ).open(url: archiveURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL),
            cache: ShelfCoverCache(countLimit: 8)
        )

        let cover = try await loader.loadCover(
            itemID: item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        let pixel = try rgbaPixel(from: cover.cgImage)
        XCTAssertGreaterThan(pixel.green, pixel.blue)
    }

    func testSkipsArchiveImageWhoseDeclaredSizeExceedsCoverLimit() async throws {
        let archiveURL = try fixtureURL("Book.cbz")
        let archiveReader = ShelfCoverArchiveReaderSpy(
            entries: [
                ArchiveEntryDescriptor(
                    path: "001.png",
                    compressedSize: 1,
                    uncompressedSize: Int64.max,
                    checksum: 0,
                    kind: .file
                ),
                ArchiveEntryDescriptor(
                    path: "002.png",
                    compressedSize: 1,
                    uncompressedSize: 128,
                    checksum: 0,
                    kind: .file
                )
            ],
            contents: ["002.png": try makePNGData(color: .green)]
        )
        let repository = ShelfRepositorySpy()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL)
        ).open(url: archiveURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL),
            archiveReader: archiveReader,
            cache: ShelfCoverCache(countLimit: 8)
        )

        _ = try await loader.loadCover(
            itemID: item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertEqual(archiveReader.streamedPaths, ["002.png"])
    }

    func testLimitsUnknownArchiveEntryProbesBeforeUsingKnownImage() async throws {
        let archiveURL = try fixtureURL("Book.cbz")
        let unknownEntries = (1...20).map { index in
            ArchiveEntryDescriptor(
                path: String(format: "%03d.asset", index),
                compressedSize: 1,
                uncompressedSize: 16,
                checksum: 0,
                kind: .file
            )
        }
        let knownImage = ArchiveEntryDescriptor(
            path: "999.png",
            compressedSize: 1,
            uncompressedSize: 128,
            checksum: 0,
            kind: .file
        )
        let archiveReader = ShelfCoverArchiveReaderSpy(
            entries: unknownEntries + [knownImage],
            contents: ["999.png": try makePNGData(color: .green)]
        )
        let repository = ShelfRepositorySpy()
        let result = try await FileImportService(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL)
        ).open(url: archiveURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let loader = ShelfCoverLoader(
            repository: repository,
            bookmarkCoder: BookmarkCoderStub(resolvedURL: archiveURL),
            archiveReader: archiveReader,
            cache: ShelfCoverCache(countLimit: 8)
        )

        _ = try await loader.loadCover(
            itemID: item.id,
            targetPixelSize: CGSize(width: 120, height: 160)
        )

        XCTAssertEqual(archiveReader.prefixedPaths.count, 8)
        XCTAssertEqual(archiveReader.streamedPaths, ["999.png"])
    }

    func testArchiveCoverGateLimitsConcurrentWork() async throws {
        let gate = ArchiveCoverConcurrencyGate(limit: 1)
        let tracker = ConcurrentWorkTracker()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    try await gate.withPermit {
                        tracker.enter()
                        defer { tracker.leave() }
                        try await Task.sleep(for: .milliseconds(20))
                    }
                }
            }
            try await group.waitForAll()
        }

        XCTAssertEqual(tracker.maximumConcurrentCount, 1)
    }

    func testArchiveCoverGateRemovesCancelledWaiterImmediately() async throws {
        let gate = ArchiveCoverConcurrencyGate(limit: 1)
        let holderStarted = expectation(description: "holder started")
        let cancelledWaiterFinished = expectation(
            description: "cancelled waiter finished"
        )
        let holder = Task {
            try await gate.withPermit {
                holderStarted.fulfill()
                try await Task.sleep(for: .seconds(10))
            }
        }
        await fulfillment(of: [holderStarted], timeout: 1)

        let waiter = Task {
            do {
                try await gate.withPermit {
                    XCTFail("Cancelled waiter must not enter the operation")
                }
            } catch is CancellationError {
                cancelledWaiterFinished.fulfill()
            }
        }
        try await Task.sleep(for: .milliseconds(20))
        waiter.cancel()

        await fulfillment(of: [cancelledWaiterFinished], timeout: 0.2)
        holder.cancel()
        _ = await holder.result
        _ = await waiter.result
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func writeTestPDF(to url: URL) throws {
        let renderer = UIGraphicsPDFRenderer(
            bounds: CGRect(x: 0, y: 0, width: 300, height: 400)
        )
        let data = renderer.pdfData { context in
            context.beginPage()
            UIColor.systemRed.setFill()
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        try data.write(to: url)
    }

    private func makePNGData(color: UIColor) throws -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
        return renderer.pngData { context in
            context.cgContext.setFillColor(color.cgColor)
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }

    private func rgbaPixel(from image: CGImage) throws -> (
        red: UInt8,
        green: UInt8,
        blue: UInt8,
        alpha: UInt8
    ) {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(
            CGContext(
                data: &bytes,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }
}

private final class ShelfCoverArchiveReaderSpy: ArchiveReading, @unchecked Sendable {
    private let lock = NSLock()
    private let storedEntries: [ArchiveEntryDescriptor]
    private let contents: [String: Data]
    private var storedStreamedPaths: [String] = []
    private var storedPrefixedPaths: [String] = []

    init(entries: [ArchiveEntryDescriptor], contents: [String: Data]) {
        storedEntries = entries
        self.contents = contents
    }

    var streamedPaths: [String] {
        lock.withLock { storedStreamedPaths }
    }

    var prefixedPaths: [String] {
        lock.withLock { storedPrefixedPaths }
    }

    func entries(in archiveURL: URL) throws -> [ArchiveEntryDescriptor] {
        storedEntries
    }

    func prefix(
        of entryPath: String,
        in archiveURL: URL,
        byteCount: Int
    ) throws -> Data {
        lock.withLock { storedPrefixedPaths.append(entryPath) }
        return Data(contents[entryPath, default: Data()].prefix(byteCount))
    }

    func stream(
        entryPath: String,
        from archiveURL: URL,
        consumer: @Sendable (Data) throws -> Void
    ) throws {
        lock.withLock { storedStreamedPaths.append(entryPath) }
        try consumer(contents[entryPath, default: Data()])
    }
}

private final class ConcurrentWorkTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var concurrentCount = 0
    private var storedMaximumConcurrentCount = 0

    var maximumConcurrentCount: Int {
        lock.withLock { storedMaximumConcurrentCount }
    }

    func enter() {
        lock.withLock {
            concurrentCount += 1
            storedMaximumConcurrentCount = max(
                storedMaximumConcurrentCount,
                concurrentCount
            )
        }
    }

    func leave() {
        lock.withLock { concurrentCount -= 1 }
    }
}

extension ShelfCoverLoaderTests {
    func testCustomPhotoSurvivesRestartAndResetBypassesCachedCover() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let pdf = root.appendingPathComponent("一号线外.pdf")
        try writeTestPDF(to: pdf)
        let db = root.appendingPathComponent("shelf.sqlite")
        let repository = GRDBShelfRepository(database: try .fileBacked(url: db))
        let coder = SystemBookmarkCoder()
        let result = try await FileImportService(repository: repository, bookmarkCoder: coder)
            .open(url: pdf, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let data = try await CoverPhoto.jpeg(from: makePNGData(color: .blue))
        try await repository.editBook(id: item.id, name: "随手记", cover: .replace(data))
        let restored = GRDBShelfRepository(database: try .fileBacked(url: db))
        let saved = try await restored.item(id: item.id)
        XCTAssertEqual(saved?.displayName, "随手记")
        XCTAssertNotNil(saved?.coverRevision)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdf.path))
        let size = CGSize(width: 120, height: 160)
        let loader = ShelfCoverLoader(repository: restored, bookmarkCoder: coder)
        let custom = try await loader.loadCover(itemID: item.id, targetPixelSize: size)
        XCTAssertEqual(custom.cgImage.width, custom.cgImage.height)
        try await restored.editBook(id: item.id, name: item.originalTitle, cover: .reset)
        let original = try await loader.loadCover(itemID: item.id, targetPixelSize: size)
        XCTAssertLessThan(original.cgImage.width, original.cgImage.height)
        let oldPhoto = try await restored.coverData(id: item.id, revision: try XCTUnwrap(saved?.coverRevision))
        XCTAssertNil(oldPhoto)
    }

    @MainActor
    func testPDFStatsIncludeEveryPageAndDoNotReportZeroForScans() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let pdf = root.appendingPathComponent("两页.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        try renderer.writePDF(to: pdf) { c in
            for line in ["一号线外。", "123 ABC"] {
                c.beginPage()
                (line as NSString).draw(at: CGPoint(x: 10, y: 10), withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
            }
        }
        let scan = root.appendingPathComponent("扫描件.pdf")
        try writeTestPDF(to: scan)
        let repo = GRDBShelfRepository(database: try .inMemory())
        let importer = FileImportService(repository: repo, bookmarkCoder: SystemBookmarkCoder())
        for url in [pdf, scan] { _ = try await importer.open(url: url, mode: .addToShelf) }
        let store = LibraryStore(repository: repo)
        try await store.load()
        await store.indexStatistics()
        let items = try await repo.items()
        let book = try XCTUnwrap(items.first { $0.displayName == "两页" })
        XCTAssertEqual(book.totalPages, 2)
        XCTAssertEqual(book.characterCount, 10)
        XCTAssertNil(book.readingProgress)
        XCTAssertEqual(items.first { $0.displayName == "扫描件" }?.countSummary, L10n.text("无可提取文字"))
    }
}
