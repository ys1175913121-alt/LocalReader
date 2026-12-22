import XCTest
@testable import LocalReader

final class ThemeImageProcessorTests: XCTestCase {
    func testInspectReturnsTypeAndPixelDimensions() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).png")
        try TestThemeImageProcessorImage.pngData().write(to: url)

        let metadata = try ThemeImageProcessor().inspect(url: url)

        XCTAssertEqual(metadata.mimeType, "image/png")
        XCTAssertEqual(metadata.pixelWidth, 1)
        XCTAssertEqual(metadata.pixelHeight, 1)
        XCTAssertGreaterThan(metadata.byteCount, 0)
    }
}

private enum TestThemeImageProcessorImage {
    static func pngData() throws -> Data {
        guard let data = Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        ) else {
            throw NSError(domain: "ThemeImageProcessorTests", code: 1)
        }
        return data
    }
}
