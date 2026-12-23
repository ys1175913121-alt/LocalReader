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
    static let shared = ArchivePageCache()
    static let defaultLimit: Int64 = 512 * 1024 * 1024
    private let rootURL: URL
    private let limit: Int64
    private var entries: [String: (bytes: Int64, lastRead: Date)] = [:]
    private var total: Int64 = 0
    private var loaded = false

    init(rootURL: URL = ArchivePageCache.defaultRootURL(), limit: Int64 = ArchivePageCache.defaultLimit) {
        self.rootURL = rootURL
        self.limit = max(0, limit)
    }

    private func loadIfNeeded() {
        let manager = FileManager.default
        try? manager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        guard !loaded else { return }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let files = try? manager.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: Array(keys)) else { return }
        for file in files {
            guard let attrs = try? file.resourceValues(forKeys: keys), attrs.isRegularFile == true,
                  attrs.isSymbolicLink != true, let bytes = attrs.fileSize else { continue }
            if file.pathExtension == "tmp" {
                try? manager.removeItem(at: file)
                continue
            }
            entries[file.lastPathComponent] = (Int64(bytes), attrs.contentModificationDate ?? .distantPast)
            total += Int64(bytes)
        }
        loaded = true
        trim()
    }

    private func trim(keeping key: String? = nil) {
        guard total > limit else { return }
        // Keep some headroom rather than sorting the index on every page turn.
        for (candidate, entry) in entries.sorted(by: { $0.value.lastRead < $1.value.lastRead }) {
            if total <= limit * 3 / 4 { break }
            if candidate == key { continue }
            let url = rootURL.appendingPathComponent(candidate)
            do {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                entries[candidate] = nil
                total -= entry.bytes
            } catch { continue }
        }
    }

    func usage() -> Int64 {
        loadIfNeeded()
        return total
    }

    func cachedURL(for key: String) -> URL? {
        loadIfNeeded()
        let url = rootURL.appendingPathComponent(key)
        guard let entry = entries[key] else { return nil }
        guard FileManager.default.fileExists(atPath: url.path) else {
            entries[key] = nil
            total -= entry.bytes
            return nil
        }
        let now = Date()
        entries[key] = (entry.bytes, now)
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        return url
    }

    func temporaryURL(for key: String) -> URL {
        loadIfNeeded()
        return rootURL.appendingPathComponent(".\(key).\(UUID().uuidString).tmp")
    }

    func promote(temporaryURL: URL, for key: String) throws -> URL {
        loadIfNeeded()
        let destination = rootURL.appendingPathComponent(key)
        let bytes = Int64(try temporaryURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        guard bytes <= limit else { throw ArchivePageLoadingError.unreadableEntry }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: temporaryURL, to: destination)
        total += bytes - (entries[key]?.bytes ?? 0)
        entries[key] = (bytes, Date())
        trim(keeping: key)
        return destination
    }

    func removeAll() throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: rootURL.path) { try manager.removeItem(at: rootURL) }
        entries.removeAll()
        total = 0
        loaded = true
        try manager.createDirectory(at: rootURL, withIntermediateDirectories: true)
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
        archiveReader: any ArchiveReading = ComicArchiveReader(reuseDecoder: true),
        securityScope: SecurityScope = .system,
        cache: ArchivePageCache? = ArchivePageCache.shared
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
