import Foundation
import UIKit
import XCTest
@testable import LocalReader

final class DirectoryImagePageLoaderTests: XCTestCase {
    func testLoaderReadsExactSingleImageFileWithoutWideningRoot() async throws {
        let root = try makeTemporaryDirectory()
        let imageURL = root.appendingPathComponent("Cover.png")
        try writeTestPNG(to: imageURL)
        let manager = ImageLoaderScopeManagerSpy()
        let loader = DirectoryImagePageLoader(
            securityScope: SecurityScope(manager: manager)
        )

        let image = try await loader.loadPage(
            rootURL: imageURL,
            page: makePage(path: "Cover.png"),
            targetPixelSize: CGSize(width: 100, height: 100)
        )

        XCTAssertGreaterThan(image.cgImage.width, 0)
        XCTAssertGreaterThan(image.cgImage.height, 0)
        XCTAssertLessThanOrEqual(image.cgImage.width, 100)
        XCTAssertLessThanOrEqual(image.cgImage.height, 100)
        XCTAssertEqual(manager.events, [.start, .stop])
    }

    func testLoaderRejectsMismatchedLocatorForSingleImageFile() async throws {
        let root = try makeTemporaryDirectory()
        let imageURL = root.appendingPathComponent("Cover.png")
        try writeTestPNG(to: imageURL)
        let loader = DirectoryImagePageLoader()

        do {
            _ = try await loader.loadPage(
                rootURL: imageURL,
                page: makePage(path: "Other.png"),
                targetPixelSize: CGSize(width: 100, height: 100)
            )
            XCTFail("Expected exact-file root validation to fail")
        } catch {
            XCTAssertEqual(error as? DirectoryImageLoadingError, .invalidRelativePath)
        }
    }

    func testResolverLocatesNestedPageUnderAuthorizedRoot() throws {
        let root = try makeTemporaryDirectory()
        let page = makePage(path: "Chapter 1/001.png")

        let resolved = try DirectoryPagePathResolver.resolve(
            rootURL: root,
            page: page
        )

        XCTAssertEqual(
            resolved.standardizedFileURL,
            root.appendingPathComponent("Chapter 1/001.png").standardizedFileURL
        )
    }

    func testResolverFallsBackToRelativePathWhenLocatorIsEmpty() throws {
        let root = try makeTemporaryDirectory()
        let page = makePage(path: "1.png", sourceLocator: "")

        let resolved = try DirectoryPagePathResolver.resolve(
            rootURL: root,
            page: page
        )

        XCTAssertEqual(
            resolved.standardizedFileURL,
            root.appendingPathComponent("1.png").standardizedFileURL
        )
    }

    func testResolverRejectsAbsoluteLocator() throws {
        let root = try makeTemporaryDirectory()
        let page = makePage(path: "safe.png", sourceLocator: "/tmp/outside.png")

        XCTAssertThrowsError(
            try DirectoryPagePathResolver.resolve(rootURL: root, page: page)
        ) { error in
            XCTAssertEqual(error as? DirectoryImageLoadingError, .invalidRelativePath)
        }
    }

    func testResolverRejectsParentTraversal() throws {
        let root = try makeTemporaryDirectory()
        let page = makePage(path: "../outside.png")

        XCTAssertThrowsError(
            try DirectoryPagePathResolver.resolve(rootURL: root, page: page)
        ) { error in
            XCTAssertEqual(error as? DirectoryImageLoadingError, .invalidRelativePath)
        }
    }

    func testResolverRejectsSymlinkEscapingAuthorizedRoot() throws {
        let root = try makeTemporaryDirectory()
        let outside = try makeTemporaryDirectory()
        let outsideImage = outside.appendingPathComponent("outside.png")
        try writeTestPNG(to: outsideImage)
        let link = root.appendingPathComponent("linked.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outsideImage)
        let page = makePage(path: "linked.png")

        XCTAssertThrowsError(
            try DirectoryPagePathResolver.resolve(rootURL: root, page: page)
        ) { error in
            XCTAssertEqual(error as? DirectoryImageLoadingError, .escapedAuthorizedRoot)
        }
    }

    func testLoaderDownsamplesLargeImageToRequestedPixelSize() async throws {
        let root = try makeTemporaryDirectory()
        let imageURL = root.appendingPathComponent("large.png")
        try writeLargePNG(to: imageURL, size: CGSize(width: 2_400, height: 1_200))
        let manager = ImageLoaderScopeManagerSpy()
        let loader = DirectoryImagePageLoader(
            securityScope: SecurityScope(manager: manager)
        )

        let image = try await loader.loadPage(
            rootURL: root,
            page: makePage(path: "large.png"),
            targetPixelSize: CGSize(width: 400, height: 400)
        )

        XCTAssertLessThanOrEqual(image.cgImage.width, 400)
        XCTAssertLessThanOrEqual(image.cgImage.height, 400)
        XCTAssertEqual(image.cgImage.width, 400)
        XCTAssertEqual(image.cgImage.height, 200)
        XCTAssertEqual(manager.events, [.start, .stop])
    }

    func testLoaderReturnsExplicitErrorForInvalidImageAndStopsScope() async throws {
        let root = try makeTemporaryDirectory()
        try Data("not an image".utf8).write(to: root.appendingPathComponent("broken.png"))
        let manager = ImageLoaderScopeManagerSpy()
        let loader = DirectoryImagePageLoader(
            securityScope: SecurityScope(manager: manager)
        )

        do {
            _ = try await loader.loadPage(
                rootURL: root,
                page: makePage(path: "broken.png"),
                targetPixelSize: CGSize(width: 300, height: 300)
            )
            XCTFail("Expected invalid image error")
        } catch {
            XCTAssertEqual(error as? DirectoryImageLoadingError, .invalidImage)
        }
        XCTAssertEqual(manager.events, [.start, .stop])
    }

    func testLoaderHonorsCancellation() async throws {
        let root = try makeTemporaryDirectory()
        try writeLargePNG(
            to: root.appendingPathComponent("large.png"),
            size: CGSize(width: 2_400, height: 1_200)
        )
        let loader = DirectoryImagePageLoader()
        let page = makePage(path: "large.png")
        let task = Task {
            try await loader.loadPage(
                rootURL: root,
                page: page,
                targetPixelSize: CGSize(width: 400, height: 400)
            )
        }

        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makePage(
        path: String,
        sourceLocator: String? = nil
    ) -> PageRecord {
        let itemID = UUID()
        let sourceID = UUID()
        return PageRecord(
            id: UUID().uuidString,
            shelfItemID: itemID,
            sourceID: sourceID,
            pageIndex: 0,
            relativePath: path,
            chapterPath: nil,
            mediaType: .png,
            byteCount: 1,
            pixelWidth: nil,
            pixelHeight: nil,
            sourceLocator: sourceLocator ?? path,
            modifiedAt: nil,
            checksum: nil
        )
    }

    private func writeLargePNG(to url: URL, size: CGSize) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let data = renderer.pngData { context in
            context.cgContext.setFillColor(UIColor.systemBlue.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: size))
        }
        try data.write(to: url)
    }
}

private final class ImageLoaderScopeManagerSpy: SecurityScopeManaging, @unchecked Sendable {
    enum Event: Equatable {
        case start
        case stop
    }

    private let lock = NSLock()
    private var storedEvents: [Event] = []

    var events: [Event] {
        lock.withLock { storedEvents }
    }

    func start(_ url: URL) -> Bool {
        lock.withLock { storedEvents.append(.start) }
        return true
    }

    func stop(_ url: URL) {
        lock.withLock { storedEvents.append(.stop) }
    }
}
