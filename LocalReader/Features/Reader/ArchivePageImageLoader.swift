import CryptoKit
import Foundation

enum ArchivePageLoadingError: LocalizedError, Equatable, Sendable {
    case invalidTargetSize
    case invalidEntryPath
    case unreadableEntry
    case invalidImage

    var errorDescription: String? {
        switch self {
        case .invalidTargetSize:
            L10n.text("无法确定页面的显示尺寸。")
        case .invalidEntryPath:
            L10n.text("页面索引包含不安全的压缩包路径。")
        case .unreadableEntry:
            L10n.text("无法读取压缩包中的页面。")
        case .invalidImage:
            L10n.text("这张图片已损坏或不是受支持的图片格式。")
        }
    }
}

actor ArchivePageCache {
    private let rootURL: URL

    init(rootURL: URL = ArchivePageCache.defaultRootURL()) {
        self.rootURL = rootURL
        try? FileManager.default.createDirectory(
            at: rootURL,
            withIntermediateDirectories: true
        )
    }

    func cachedURL(for key: String) -> URL? {
        let url = rootURL.appendingPathComponent(key, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func temporaryURL(for key: String) -> URL {
        rootURL.appendingPathComponent(".\(key).\(UUID().uuidString).tmp")
    }

    func promote(temporaryURL: URL, for key: String) throws -> URL {
        let destination = rootURL.appendingPathComponent(key, isDirectory: false)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporaryURL, to: destination)
        return destination
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: rootURL)
        try? FileManager.default.createDirectory(
            at: rootURL,
            withIntermediateDirectories: true
        )
    }

    private static func defaultRootURL() -> URL {
        let caches = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        )[0]
        return caches.appendingPathComponent(
            "ArchivePages",
            isDirectory: true
        )
    }
}

struct ArchivePageImageLoader: ImagePageLoading, Sendable {
    let archiveReader: any ArchiveReading
    let securityScope: SecurityScope
    let cache: ArchivePageCache?

    init(
        archiveReader: any ArchiveReading = ComicArchiveReader(),
        securityScope: SecurityScope = .system,
        cache: ArchivePageCache? = ArchivePageCache()
    ) {
        self.archiveReader = archiveReader
        self.securityScope = securityScope
        self.cache = cache
    }

    func loadPage(
        rootURL: URL,
        page: PageRecord,
        targetPixelSize: CGSize
    ) async throws -> ReaderPageImage {
        let maximumPixelSize = max(targetPixelSize.width, targetPixelSize.height)
        guard maximumPixelSize.isFinite, maximumPixelSize > 0 else {
            throw ArchivePageLoadingError.invalidTargetSize
        }
        let rawLocator = page.sourceLocator.isEmpty
            ? page.relativePath
            : page.sourceLocator
        let entryPath: String
        do {
            entryPath = try ArchivePath(rawLocator).value
        } catch {
            throw ArchivePageLoadingError.invalidEntryPath
        }

        // The built-in comic can change between builds at the same app path.
        // Avoid redisplaying extracted pages from an older sample.
        guard let cache, rootURL != (try? SampleBook.night.url) else {
            return try inMemoryPage(url: rootURL, path: entryPath, size: Int(ceil(maximumPixelSize)))
        }
        let key = Self.cacheKey(archiveURL: rootURL, page: page, entryPath: entryPath)
        if let cachedURL = await cache.cachedURL(for: key) {
            return try await decodeCached(
                url: cachedURL,
                targetPixelSize: targetPixelSize
            )
        }

        let archiveReader = archiveReader
        let securityScope = securityScope
        let temporaryURL = await cache.temporaryURL(for: key)
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: temporaryURL)
            FileManager.default.createFile(atPath: temporaryURL.path, contents: nil)
            let sink: ArchiveFileSink
            do { sink = try ArchiveFileSink(url: temporaryURL) } catch {
                try? FileManager.default.removeItem(at: temporaryURL)
                throw ArchivePageLoadingError.unreadableEntry
            }
            do {
                try securityScope.withAccess(to: rootURL) { scopedURL in
                    try archiveReader.stream(
                        entryPath: entryPath,
                        from: scopedURL,
                        consumer: { data in
                            try Task.checkCancellation()
                            try sink.append(data)
                        }
                    )
                }
                try sink.close()
                return try await cache.promote(
                    temporaryURL: temporaryURL,
                    for: key
                )
            } catch is CancellationError {
                try? sink.close()
                try? FileManager.default.removeItem(at: temporaryURL)
                throw CancellationError()
            } catch {
                try? sink.close()
                try? FileManager.default.removeItem(at: temporaryURL)
                throw ArchivePageLoadingError.unreadableEntry
            }
        }

        let cachedURL: URL
        do {
            cachedURL = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ArchivePageLoadingError {
            throw error
        } catch {
            throw ArchivePageLoadingError.unreadableEntry
        }
        return try await decodeCached(
            url: cachedURL,
            targetPixelSize: targetPixelSize
        )
    }

    private func inMemoryPage(url: URL, path: String, size: Int) throws -> ReaderPageImage {
        let buffer = ArchiveDataAccumulator(limit: Int(ArchiveLimits.standard.maximumPageBytes))
        try securityScope.withAccess(to: url) { scoped in
            try archiveReader.stream(entryPath: path, from: scoped) { chunk in
                try Task.checkCancellation()
                try buffer.append(chunk)
            }
        }
        try Task.checkCancellation()
        return ReaderPageImage(cgImage: try CoverPhoto.thumbnail(data: buffer.data, size: size))
    }

    private func decodeCached(
        url: URL,
        targetPixelSize: CGSize
    ) async throws -> ReaderPageImage {
        let task = Task.detached(priority: .userInitiated) {
            do {
                return try ImagePageDecoder.decode(
                    url: url,
                    targetPixelSize: targetPixelSize
                )
            } catch is DirectoryImageLoadingError {
                throw ArchivePageLoadingError.invalidImage
            }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func cacheKey(
        archiveURL: URL,
        page: PageRecord,
        entryPath: String
    ) -> String {
        let value = [
            archiveURL.standardizedFileURL.path,
            page.id,
            entryPath,
            page.checksum ?? ""
        ].joined(separator: "|")
        return SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

private final class ArchiveFileSink: @unchecked Sendable {
    private let handle: FileHandle

    private var written: Int64 = 0

    init(url: URL) throws {
        handle = try FileHandle(forWritingTo: url)
    }

    func append(_ data: Data) throws {
        written += Int64(data.count)
        guard written <= ArchiveLimits.standard.maximumPageBytes else { throw ArchiveIndexError.pageSizeLimit }
        try handle.write(contentsOf: data)
    }

    func close() throws {
        try handle.close()
    }
}
