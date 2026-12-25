import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import QuickLookThumbnailing
import UIKit
import UniformTypeIdentifiers

enum ShelfCoverError: LocalizedError, Equatable, Sendable {
    case itemNotFound
    case sourceNotFound
    case bookmarkMissing
    case bookmarkInvalid
    case bookmarkStale
    case manifestMissing
    case emptyManifest
    case unsupportedFormat
    case invalidTargetSize
    case invalidPDF
    case invalidArchiveCover
    case archiveEntryTooLarge

    var errorDescription: String? {
        switch self {
        case .itemNotFound: L10n.text("找不到这个书架项目。")
        case .sourceNotFound: L10n.text("找不到这个项目的来源。")
        case .bookmarkMissing: L10n.text("这个项目缺少本地访问凭据。")
        case .bookmarkInvalid: L10n.text("无法恢复这个项目的位置。")
        case .bookmarkStale: L10n.text("这个项目的位置已经失效。")
        case .manifestMissing: L10n.text("这个项目还没有页面索引。")
        case .emptyManifest: L10n.text("这个项目没有可用页面。")
        case .unsupportedFormat: L10n.text("当前格式还不能生成封面。")
        case .invalidTargetSize: L10n.text("无法确定封面尺寸。")
        case .invalidPDF: L10n.text("无法读取 PDF 首页。")
        case .invalidArchiveCover: L10n.text("无法读取压缩包首张图片。")
        case .archiveEntryTooLarge: L10n.text("压缩包首张图片过大，无法生成封面。")
        }
    }
}

struct ShelfCoverImage: @unchecked Sendable {
    let cgImage: CGImage
}

protocol ShelfCoverLoading: Sendable {
    func loadCover(
        itemID: UUID,
        targetPixelSize: CGSize
    ) async throws -> ShelfCoverImage
}

actor ShelfCoverCache {
    private let storage = NSCache<NSString, UIImage>()

    init(countLimit: Int = 80) {
        storage.countLimit = max(countLimit, 1)
    }

    func image(for key: String) -> ShelfCoverImage? {
        guard let image = storage.object(forKey: key as NSString),
              let cgImage = image.cgImage
        else {
            return nil
        }
        return ShelfCoverImage(cgImage: cgImage)
    }

    func insert(_ image: ShelfCoverImage, for key: String) {
        storage.setObject(UIImage(cgImage: image.cgImage), forKey: key as NSString)
    }
}

struct ShelfCoverLoader: ShelfCoverLoading, Sendable {
    let repository: any ShelfRepository
    let bookmarkCoder: any BookmarkCoding
    let imagePageLoader: any ImagePageLoading
    let archiveReader: any ArchiveReading
    let securityScope: SecurityScope
    let cache: ShelfCoverCache

    init(
        repository: any ShelfRepository,
        bookmarkCoder: any BookmarkCoding,
        imagePageLoader: any ImagePageLoading = UnifiedImagePageLoader(),
        archiveReader: any ArchiveReading = ComicArchiveReader(),
        securityScope: SecurityScope = .system,
        cache: ShelfCoverCache = ShelfCoverCache()
    ) {
        self.repository = repository
        self.bookmarkCoder = bookmarkCoder
        self.imagePageLoader = imagePageLoader
        self.archiveReader = archiveReader
        self.securityScope = securityScope
        self.cache = cache
    }

    func loadCover(
        itemID: UUID,
        targetPixelSize: CGSize
    ) async throws -> ShelfCoverImage {
        try Task.checkCancellation()
        let maximumPixelSize = max(targetPixelSize.width, targetPixelSize.height)
        guard maximumPixelSize.isFinite, maximumPixelSize > 0 else {
            throw ShelfCoverError.invalidTargetSize
        }
        guard let item = try await repository.item(id: itemID) else {
            throw ShelfCoverError.itemNotFound
        }
        let key = cacheKey(item: item, targetPixelSize: targetPixelSize)
        if let cached = await cache.image(for: key) { return cached }
        if let revision = item.coverRevision,
           let data = try await repository.coverData(id: item.id, revision: revision) {
            let image = try CoverPhoto.thumbnail(data: data, size: Int(min(1440, ceil(maximumPixelSize))))
            let result = ShelfCoverImage(cgImage: image)
            await cache.insert(result, for: key)
            return result
        }
        guard item.archiveLink == nil else { throw ShelfCoverError.itemNotFound }
        guard let sourceID = item.activeSourceID,
              let source = try await repository.source(id: sourceID),
              source.shelfItemID == item.id
        else {
            throw ShelfCoverError.sourceNotFound
        }

        let bookmarkData = source.bookmarkData ?? item.bookmarkData
        guard !bookmarkData.isEmpty else {
            throw ShelfCoverError.bookmarkMissing
        }
        let resolved: (url: URL, isStale: Bool)
        do {
            resolved = try bookmarkCoder.resolve(data: bookmarkData)
        } catch {
            throw ShelfCoverError.bookmarkInvalid
        }
        guard !resolved.isStale else { throw ShelfCoverError.bookmarkStale }

        let cover: ShelfCoverImage
        if item.format == .pdf {
            cover = try await renderPDFCover(
                url: resolved.url,
                targetPixelSize: targetPixelSize
            )
        } else if item.format.isWordDocument {
            cover = try await renderQuickLookCover(
                url: resolved.url,
                targetPixelSize: targetPixelSize
            )
        } else if item.sourceKind == .archive, source.displayLocation.contains("/"),
                  let first = try await repository.firstPage(shelfItemID: item.id, sourceID: source.id) {
            // Split volumes share an archive but each has its own first page.
            let page = try await imagePageLoader.loadPage(rootURL: resolved.url, page: first,
                                                         targetPixelSize: targetPixelSize)
            cover = ShelfCoverImage(cgImage: page.cgImage)
        } else if item.sourceKind == .archive {
            guard item.format.isComicArchive else {
                throw ShelfCoverError.unsupportedFormat
            }
            do {
                cover = try await renderArchiveCover(
                    url: resolved.url,
                    targetPixelSize: targetPixelSize
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ShelfCoverError.unsupportedFormat
            }
        } else if item.readerKind == .imagePages
            || (source.kind == .imageDirectory && item.readerKind == .quickLook),
                  item.format.isImage || source.kind == .imageDirectory
        {
            // A cover only needs page zero, even for directories with thousands of images.
            let firstPage: PageRecord
            if let stored = try await repository.firstPage(shelfItemID: item.id, sourceID: source.id) {
                firstPage = stored
            } else if item.sourceKind == .localFile, item.format.isImage,
                      let page = SingleImageManifest.make(item: item, source: source).pages.first {
                firstPage = page
            } else {
                throw ShelfCoverError.manifestMissing
            }
            let pageImage = try await imagePageLoader.loadPage(
                rootURL: resolved.url,
                page: firstPage,
                targetPixelSize: targetPixelSize
            )
            cover = ShelfCoverImage(cgImage: pageImage.cgImage)
        } else {
            throw ShelfCoverError.unsupportedFormat
        }

        try Task.checkCancellation()
        await cache.insert(cover, for: key)
        return cover
    }

    private func renderQuickLookCover(
        url: URL,
        targetPixelSize: CGSize
    ) async throws -> ShelfCoverImage {
        try Task.checkCancellation()
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }
        let size = CGSize(
            width: max(1, min(targetPixelSize.width, 1024)),
            height: max(1, min(targetPixelSize.height, 1024))
        )
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: 1,
            representationTypes: .thumbnail
        )
        do {
            let representation = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            return ShelfCoverImage(cgImage: representation.cgImage)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ShelfCoverError.unsupportedFormat
        }
    }

    private func renderPDFCover(
        url: URL,
        targetPixelSize: CGSize
    ) async throws -> ShelfCoverImage {
        let scope = securityScope
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try scope.withAccess(to: url) { scopedURL in
                guard let document = PDFDocument(url: scopedURL),
                      let page = document.page(at: 0)
                else {
                    throw ShelfCoverError.invalidPDF
                }
                let thumbnail = page.thumbnail(of: targetPixelSize, for: .mediaBox)
                guard let image = thumbnail.cgImage else {
                    throw ShelfCoverError.invalidPDF
                }
                return ShelfCoverImage(cgImage: image)
            }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func renderArchiveCover(
        url: URL,
        targetPixelSize: CGSize
    ) async throws -> ShelfCoverImage {
        let scope = securityScope
        let archiveReader = archiveReader
        let gate = ArchiveCoverConcurrencyGate.shared
        return try await gate.withPermit {
            try await Self.renderArchiveCoverContents(
                url: url,
                targetPixelSize: targetPixelSize,
                scope: scope,
                archiveReader: archiveReader
            )
        }
    }

    private static func renderArchiveCoverContents(
        url: URL,
        targetPixelSize: CGSize,
        scope: SecurityScope,
        archiveReader: any ArchiveReading
    ) async throws -> ShelfCoverImage {
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try scope.withAccess(to: url) { scopedURL in
                let archiveEntries = try archiveReader.entries(in: scopedURL)
                try Task.checkCancellation()
                var candidates: [ArchiveEntryDescriptor] = []
                candidates.reserveCapacity(archiveEntries.count)
                for descriptor in archiveEntries {
                    try Task.checkCancellation()
                    if descriptor.kind == .file,
                       (try? ArchivePath(descriptor.path))?.isMetadata == false
                    {
                        candidates.append(descriptor)
                    }
                }
                let entries = candidates
                    .sorted { lhs, rhs in
                        let result = NaturalPathSort().compare(lhs.path, rhs.path)
                        if result == .orderedSame {
                            return lhs.path.utf8.lexicographicallyPrecedes(rhs.path.utf8)
                        }
                        return result == .orderedAscending
                    }
                try Task.checkCancellation()
                let thumbnailOptions = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: Int(
                        ceil(max(targetPixelSize.width, targetPixelSize.height))
                    )
                ] as CFDictionary

                var unknownProbeCount = 0
                for entry in entries {
                    try Task.checkCancellation()
                    guard entry.uncompressedSize >= 0,
                          entry.uncompressedSize <= Self.maxArchiveCoverEntryBytes
                    else {
                        continue
                    }
                    do {
                        if Self.imageFormat(for: entry.path) == nil {
                            guard unknownProbeCount < Self.maxUnknownArchiveCoverProbes else {
                                continue
                            }
                            unknownProbeCount += 1
                            let prefix = try archiveReader.prefix(
                                of: entry.path,
                                in: scopedURL,
                                byteCount: 64 * 1024
                            )
                            guard let source = CGImageSourceCreateWithData(
                                prefix as CFData,
                                [kCGImageSourceShouldCache: false] as CFDictionary
                            ), let identifier = CGImageSourceGetType(source) as String?,
                                  let type = UTType(identifier),
                                  ImageTypeDetector.map(type: type) != nil
                            else {
                                continue
                            }
                        }
                        let accumulator = ArchiveDataAccumulator(
                            limit: Int(Self.maxArchiveCoverEntryBytes)
                        )
                        try archiveReader.stream(
                            entryPath: entry.path,
                            from: scopedURL,
                            consumer: { chunk in
                                try Task.checkCancellation()
                                try accumulator.append(chunk)
                            }
                        )
                        guard let source = CGImageSourceCreateWithData(
                            accumulator.data as CFData,
                            [kCGImageSourceShouldCache: false] as CFDictionary
                        ), let image = CGImageSourceCreateThumbnailAtIndex(
                            source,
                            0,
                            thumbnailOptions
                        ) else {
                            continue
                        }
                        return ShelfCoverImage(cgImage: image)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        continue
                    }
                }
                throw ShelfCoverError.invalidArchiveCover
            }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func imageFormat(for path: String) -> FileFormat? {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": .jpeg
        case "png": .png
        case "gif": .gif
        case "webp": .webp
        case "tif", "tiff": .tiff
        case "bmp": .bmp
        case "heic", "heif": .heif
        case "avif": .avif
        default: nil
        }
    }

    private static let maxArchiveCoverEntryBytes: Int64 = 32 * 1024 * 1024
    private static let maxUnknownArchiveCoverProbes = 8

    private func cacheKey(item: ShelfItem, targetPixelSize: CGSize) -> String {
        let width = Int(targetPixelSize.width.rounded(.up))
        let height = Int(targetPixelSize.height.rounded(.up))
        return "\(item.id.uuidString.lowercased()):\(item.coverRevision ?? item.fileFingerprint):\(width)x\(height)"
    }
}

actor ArchiveCoverConcurrencyGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    static let shared = ArchiveCoverConcurrencyGate(limit: 2)

    private let limit: Int
    private var activeCount = 0
    private var waiters: [Waiter] = []

    init(limit: Int) {
        precondition(limit > 0)
        self.limit = limit
    }

    func withPermit<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        guard activeCount >= limit else {
            activeCount += 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else {
            return
        }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }

    private func release() {
        guard !waiters.isEmpty else {
            activeCount -= 1
            return
        }
        waiters.removeFirst().continuation.resume()
    }
}

final class ArchiveDataAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private let limit: Int
    private var storage = Data()

    init(limit: Int) {
        self.limit = limit
    }

    var data: Data {
        lock.withLock { storage }
    }

    func append(_ chunk: Data) throws {
        try lock.withLock {
            guard storage.count <= limit - chunk.count else {
                throw ShelfCoverError.archiveEntryTooLarge
            }
            storage.append(chunk)
        }
    }
}
