import XCTest
@testable import LocalReader

final class FormatSnifferTests: XCTestCase {
    func testDetectsZIPRAR7ZAndPDFByMagicBytes() {
        XCTAssertEqual(FormatSniffer.detect(prefix: Data([0x50, 0x4B, 0x03, 0x04]), fileExtension: "bin"), .zip)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]), fileExtension: "bin"), .rar)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]), fileExtension: "bin"), .sevenZip)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data("%PDF".utf8), fileExtension: "bin"), .pdf)
    }

    func testComicExtensionsRefineContainerKind() {
        XCTAssertEqual(FormatSniffer.detect(prefix: Data([0x50, 0x4B, 0x03, 0x04]), fileExtension: "cbz"), .cbz)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]), fileExtension: "cbr"), .cbr)
    }

    func testSupportedExtensionsAreRecognizedWithoutMagicBytes() {
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "tar"), .tar)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "cbt"), .cbt)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "gz"), .gzip)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "txt"), .text)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "markdown"), .markdown)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "htm"), .html)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "doc"), .doc)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data(), fileExtension: "docx"), .docx)
    }

    func testDetectsWordDocumentsWithoutMisclassifyingDocxAsZip() {
        XCTAssertEqual(FormatSniffer.detect(prefix: Data([0x50, 0x4B, 0x03, 0x04]), fileExtension: "docx"), .docx)
        XCTAssertEqual(FormatSniffer.detect(prefix: Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]), fileExtension: "doc"), .doc)
        XCTAssertTrue(FileFormat.doc.isWordDocument)
        XCTAssertTrue(FileFormat.docx.isWordDocument)
        XCTAssertEqual(FileFormat.doc.defaultSourceKind, .localFile)
        XCTAssertEqual(FileFormat.docx.defaultSourceKind, .localFile)
        XCTAssertEqual(FileFormat.doc.defaultReaderKind, .quickLook)
        XCTAssertEqual(FileFormat.docx.defaultReaderKind, .quickLook)
    }

    func testKnownFormatProvidesSingleExtensionMappingForScannerFastPath() {
        let expected: [(String, FileFormat)] = [
            ("CBZ", .cbz),
            ("pdf", .pdf),
            ("jpeg", .jpeg),
            ("txt", .text),
            ("markdown", .markdown),
            ("html", .html),
        ]

        for (fileExtension, format) in expected {
            XCTAssertEqual(
                FormatSniffer.knownFormat(forExtension: fileExtension),
                format
            )
        }
        XCTAssertNil(FormatSniffer.knownFormat(forExtension: "unknown"))
    }
}
