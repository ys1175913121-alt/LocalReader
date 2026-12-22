import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum CoverChange: Sendable, Equatable {
    case keep, reset, replace(Data)
}

enum CoverPhoto {
    static func thumbnail(data: Data, size: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    // Decode off the main thread. Re-encode only the pixels, without photo metadata.
    static func jpeg(from data: Data) async throws -> Data {
        let image = try thumbnail(data: data, size: 1440)
        let buffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.89] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return buffer as Data
    }
}

struct BookStatistics: Sendable, Equatable {
    let pages: Int?
    let characters: Int

    static func count(_ text: String) -> Int {
        text.reduce(into: 0) { count, ch in
            if ch.isLetter || ch.isNumber { count += 1 }
        }
    }

    static func read(url: URL, format: FileFormat) throws -> Self {
        if format == .pdf {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            var characters = 0
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                characters += try autoreleasepool {
                    guard let page = pdf.page(at: index) else { throw CocoaError(.fileReadCorruptFile) }
                    return count(page.string ?? "")
                }
            }
            return Self(pages: pdf.pageCount, characters: characters)
        }
        let book = try BookText.load(url, format: format)
        return Self(pages: nil, characters: book.chapters.reduce(0) { $0 + count($1.body) })
    }

    static func inspect(_ item: ShelfItem, repository: any ShelfRepository) async throws -> Self {
        var data = item.bookmarkData
        if let id = item.activeSourceID, let source = try await repository.source(id: id),
           source.shelfItemID == item.id, let bookmark = source.bookmarkData {
            data = bookmark
        }
        let location = try SystemBookmarkCoder().resolve(data: data)
        guard !location.isStale else { throw ShelfCoverError.bookmarkStale }
        return try SecurityScope.system.withAccess(to: location.url) {
            try read(url: $0, format: item.format)
        }
    }
}

extension ShelfItem {
    var pageSummary: String? {
        if let progress = readingProgress { return progress.pageLabel }
        return totalPages.map { L10n.text("共 %@ 页", String($0)) }
    }

    var countSummary: String? {
        guard let count = characterCount else { return nil }
        if count == 0 && format == .pdf { return L10n.text("无可提取文字") }
        return L10n.text("%@ 字", count.formatted(.number.locale(L10n.locale)))
    }
}

extension Date {
    var readingTime: String {
        let calendar = Calendar.current
        let clock = formatted(.dateTime.locale(L10n.locale).hour().minute())
        if calendar.isDateInToday(self) { return L10n.text("今天 %@", clock) }
        if calendar.isDateInYesterday(self) { return L10n.text("昨天 %@", clock) }
        return formatted(.dateTime.locale(L10n.locale).year().month().day())
    }
}
