import CryptoKit
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import LocalReader

final class DirectoryIndexerTests: XCTestCase {
    func testRecursivelyIndexesImagesInNaturalRelativePathOrder() throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("Chapter 2/1.png"))
        try writeTestPNG(to: root.appendingPathComponent("Chapter 1/10.png"))
        try writeTestPNG(to: root.appendingPathComponent("Chapter 1/2.png"))
        try writeTestPNG(to: root.appendingPathComponent("Chapter 1/1.png"))
        try Data("not an image".utf8).write(to: root.appendingPathComponent("notes.txt"))

        let manifest = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: UUID(),
            sourceID: UUID()
        )

        XCTAssertEqual(
            manifest.pages.map(\.relativePath),
            ["Chapter 1/1.png", "Chapter 1/2.png", "Chapter 1/10.png", "Chapter 2/1.png"]
        )
        XCTAssertEqual(manifest.pages.map(\.pageIndex), [0, 1, 2, 3])
        XCTAssertEqual(manifest.skippedCount, 1)
        XCTAssertEqual(Set(manifest.pages.map(\.id)).count, 4)
        XCTAssertTrue(manifest.pages.allSatisfy { $0.pixelWidth == nil && $0.pixelHeight == nil })
        let firstPage = try XCTUnwrap(manifest.pages.first)
        XCTAssertEqual(firstPage.chapterPath, "Chapter 1")
        XCTAssertEqual(firstPage.mediaType, .png)
        XCTAssertGreaterThan(firstPage.byteCount, 0)
        XCTAssertEqual(firstPage.sourceLocator, firstPage.relativePath)
        XCTAssertNotNil(firstPage.modifiedAt)
    }

    func testSkipsHiddenFilesPackagesAndSymbolicLinks() throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("visible.png"))
        try writeTestPNG(to: root.appendingPathComponent(".hidden.png"))
        try writeTestPNG(to: root.appendingPathComponent("Package.bundle/image.png"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("linked.png"),
            withDestinationURL: root.appendingPathComponent("visible.png")
        )

        let manifest = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: UUID(),
            sourceID: UUID()
        )

        XCTAssertEqual(manifest.pages.map(\.relativePath), ["visible.png"])
        XCTAssertEqual(manifest.skippedCount, 0)
    }

    func testEmptyDirectoryThrowsNoImages() throws {
        let root = try makeTemporaryDirectory()

        XCTAssertThrowsError(
            try DirectoryIndexer().index(
                rootURL: root,
                shelfItemID: UUID(),
                sourceID: UUID()
            )
        ) { error in
            XCTAssertEqual(error as? DirectoryIndexError, .noImages)
        }
    }

    func testStableSourceFingerprintAndPageIDsForSameDirectorySnapshot() throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("1.png"))
        let shelfItemID = UUID()
        let sourceID = UUID()

        let first = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: shelfItemID,
            sourceID: sourceID
        )
        let second = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: shelfItemID,
            sourceID: sourceID
        )

        XCTAssertEqual(first.sourceFingerprint, second.sourceFingerprint)
        XCTAssertEqual(first.pages.map(\.id), second.pages.map(\.id))
    }

    func testPageIDsAndSourceFingerprintFollowHashContract() throws {
        let root = try makeTemporaryDirectory()
        let firstURL = root.appendingPathComponent("Chapter 1/2.png")
        let secondURL = root.appendingPathComponent("Chapter 1/10.png")
        try writeTestPNG(to: firstURL)
        try writeTestPNG(to: secondURL)
        let sourceID = try XCTUnwrap(
            UUID(uuidString: "ABCDEF01-2345-6789-ABCD-EF0123456789")
        )

        let manifest = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: UUID(),
            sourceID: sourceID
        )
        let expectedPageIDs = try [
            expectedPageID(
                sourceID: sourceID,
                relativePath: "Chapter 1/2.png",
                fileURL: firstURL
            ),
            expectedPageID(
                sourceID: sourceID,
                relativePath: "Chapter 1/10.png",
                fileURL: secondURL
            )
        ]

        XCTAssertEqual(manifest.pages.map(\.id), expectedPageIDs)
        XCTAssertEqual(
            manifest.sourceFingerprint,
            sha256(expectedPageIDs.joined(separator: "\n"))
        )
    }

    func testChangingSourceIDChangesPageIDsAndSourceFingerprint() throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("1.png"))
        let shelfItemID = UUID()
        let firstSourceID = try XCTUnwrap(
            UUID(uuidString: "11111111-1111-1111-1111-111111111111")
        )
        let secondSourceID = try XCTUnwrap(
            UUID(uuidString: "22222222-2222-2222-2222-222222222222")
        )

        let first = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: shelfItemID,
            sourceID: firstSourceID
        )
        let second = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: shelfItemID,
            sourceID: secondSourceID
        )

        XCTAssertNotEqual(first.pages.map(\.id), second.pages.map(\.id))
        XCTAssertNotEqual(first.sourceFingerprint, second.sourceFingerprint)
    }

    func testDetectsImageContentInsteadOfTrustingFileExtension() throws {
        let root = try makeTemporaryDirectory()
        try writeTestJPEG(to: root.appendingPathComponent("cover.asset"))
        try writeTestPNG(to: root.appendingPathComponent("real-image.data"))
        try Data("not an image".utf8).write(
            to: root.appendingPathComponent("fake-image.png")
        )

        let manifest = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: UUID(),
            sourceID: UUID()
        )

        XCTAssertEqual(manifest.pages.map(\.relativePath), ["cover.asset", "real-image.data"])
        XCTAssertEqual(manifest.pages.map(\.mediaType), [.jpeg, .png])
        XCTAssertEqual(manifest.skippedCount, 1)
    }

    func testMapsEverySupportedImageTypeIdentifier() throws {
        let webP = try XCTUnwrap(UTType("org.webmproject.webp"))
        let avif = try XCTUnwrap(
            UTType("public.avif") ?? UTType("org.aomedia.avif")
        )
        let mappings: [(UTType, FileFormat)] = [
            (.jpeg, .jpeg),
            (.png, .png),
            (.gif, .gif),
            (.tiff, .tiff),
            (.bmp, .bmp),
            (.heif, .heif),
            (webP, .webp),
            (avif, .avif)
        ]

        for (type, expected) in mappings {
            XCTAssertEqual(ImageTypeDetector.map(type: type), expected)
        }
    }

    func testIndexesOneThousandNaturallyOrderedPagesWithoutDecodingPixels() throws {
        let root = try makeTemporaryDirectory()
        for index in stride(from: 1_000, through: 1, by: -1) {
            try writeTestPNG(
                to: root.appendingPathComponent(
                    "Chapter \((index - 1) / 100 + 1)/\(index).png"
                )
            )
        }

        let manifest = try DirectoryIndexer().index(
            rootURL: root,
            shelfItemID: UUID(),
            sourceID: UUID()
        )

        XCTAssertEqual(manifest.pages.count, 1_000)
        XCTAssertEqual(manifest.pages.first?.relativePath, "Chapter 1/1.png")
        XCTAssertEqual(manifest.pages.last?.relativePath, "Chapter 10/1000.png")
        XCTAssertTrue(
            manifest.pages.allSatisfy {
                $0.pixelWidth == nil && $0.pixelHeight == nil
            }
        )
    }

    func testCancelledTaskStopsBeforeDirectoryEnumeration() async throws {
        let root = try makeTemporaryDirectory()
        try writeTestPNG(to: root.appendingPathComponent("1.png"))
        let task = Task.detached {
            withUnsafeCurrentTask { currentTask in
                currentTask?.cancel()
            }
            return try DirectoryIndexer().index(
                rootURL: root,
                shelfItemID: UUID(),
                sourceID: UUID()
            )
        }

        do {
            _ = try await task.value
            XCTFail("Expected directory indexing to stop after cancellation")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    private func expectedPageID(
        sourceID: UUID,
        relativePath: String,
        fileURL: URL
    ) throws -> String {
        let values = try fileURL.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey]
        )
        let byteCount = try XCTUnwrap(values.fileSize)
        let timestamp = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        let input = [
            sourceID.uuidString,
            relativePath,
            String(byteCount),
            String(timestamp)
        ].joined(separator: "\u{0}")
        return sha256(input)
    }

    private func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func writeTestJPEG(to url: URL) throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
        let data = renderer.jpegData(withCompressionQuality: 1) { context in
            context.cgContext.setFillColor(UIColor.black.cgColor)
            context.cgContext.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        try data.write(to: url)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
