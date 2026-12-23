import Foundation
import CoreGraphics
import PLzmaSDK

enum SevenZipFailure: LocalizedError, Equatable {
    case missing(Int), invalid, unlock, empty, disk

    var errorDescription: String? {
        switch self {
        case .missing(let number):
            L10n.text("无法读取分卷 %@。请检查文件是否齐全，或选择整个文件夹授权访问。", String(format: ".%03d", number))
        case .invalid: L10n.text("分卷不完整或格式错误，请检查原文件。")
        case .unlock: L10n.text("密码错误或压缩包损坏，请核对后重试。")
        case .empty: L10n.text("压缩包中没有可阅读的 PDF 或图片。")
        case .disk: L10n.text("临时空间不足，请释放空间后重试。")
        }
    }
}

struct SevenZipSource: Identifiable, Sendable {
    let id = UUID()
    let first: URL
    let grants: [URL]
    var split: Bool { first.pathExtension == "001" }

    static func single(_ url: URL) -> Bool { ["7z", "cb7"].contains(url.pathExtension.lowercased()) }

    static func parts(_ files: [URL]) -> Self? {
        guard let file = files.first, single(file.deletingPathExtension()) else { return nil }
        let base = file.deletingPathExtension()
        guard files.allSatisfy({
            $0.deletingPathExtension().standardizedFileURL.path == base.standardizedFileURL.path &&
            $0.pathExtension.count == 3 && (Int($0.pathExtension) ?? 0) > 0
        }) else { return nil }
        return Self(first: files.first { $0.pathExtension == "001" } ?? base.appendingPathExtension("001"),
                    grants: files)
    }

    // Only intercept a folder containing one volume set. Mixed libraries still
    // use the regular directory importer and retain their hierarchy.
    static func folder(_ url: URL, matching name: String? = nil) -> Self? {
        SecurityScope.system.withAccess(to: url) { root in
            if let name {
                return Self(first: root.appendingPathComponent(name), grants: [root])
            }
            guard let list = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                       options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) else { return nil }
            var files: [URL] = []
            for case let file as URL in list {
                guard single(file.deletingPathExtension()), files.count < 999 else { return nil }
                files.append(file)
            }
            guard let source = parts(files) else { return nil }
            return Self(first: source.first, grants: [root])
        }
    }

    // The 7z signature header points to the end of the logical archive. This
    // distinguishes a missing last part from an incorrect password.
    func volumes() throws -> (urls: [URL], bytes: UInt64) {
        var parts: [URL] = []
        var total: UInt64 = 0
        var required: UInt64 = 32
        let urls = Dictionary(grants.map { ($0.standardizedFileURL.path, $0) }, uniquingKeysWith: { a, _ in a })
        repeat {
            try Task.checkCancellation()
            let n = parts.count + 1
            guard n <= 999 else { throw SevenZipFailure.invalid }
            let path = n == 1 ? first : first.deletingPathExtension().appendingPathExtension(String(format: "%03d", n))
            let url = urls[path.standardizedFileURL.path] ?? path
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0, let handle = try? FileHandle(forReadingFrom: url)
            else { throw SevenZipFailure.missing(n) }
            defer { try? handle.close() }
            if n == 1 {
                guard let data = try handle.read(upToCount: 32), data.count == 32,
                      data.starts(with: [0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c]) else { throw SevenZipFailure.invalid }
                for offset in [12, 20] {
                    let value = data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
                    guard value <= UInt64(Int64.max) - required else { throw SevenZipFailure.invalid }
                    required += value
                }
            }
            parts.append(url)
            total += UInt64(size)
            if !split && total < required { throw SevenZipFailure.invalid }
        } while total < required
        return (parts, total)
    }

    func partCount() async throws -> Int {
        let scopes = grants.filter { $0.startAccessingSecurityScopedResource() }
        defer { scopes.forEach { $0.stopAccessingSecurityScopedResource() } }
        return try volumes().urls.count
    }

    func open(password: String) async throws -> SevenZipBooks {
        let scopes = grants.filter { $0.startAccessingSecurityScopedResource() }
        defer { scopes.forEach { $0.stopAccessingSecurityScopedResource() } }
        let set = try volumes()
        do {
            let streams = try set.urls.map { try InStream(path: PLzmaSDK.Path($0.path)) }
            let decoder = try PLzmaSDK.Decoder(stream: InStream(streams: streams), fileType: .sevenZ)
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                if !password.isEmpty { try decoder.setPassword(password) }
                guard try decoder.open() else { throw SevenZipFailure.unlock }
                return try extract(decoder, bytes: set.bytes)
            } onCancel: { try? decoder.abort() }
        } catch is PLzmaSDK.Exception {
            try Task.checkCancellation()
            throw SevenZipFailure.unlock
        }
    }

    private func extract(_ decoder: PLzmaSDK.Decoder, bytes: UInt64) throws -> SevenZipBooks {
        let limits = ArchiveLimits.standard
        let count = try decoder.count()
        guard count <= limits.maximumEntryCount else { throw ArchiveIndexError.tooManyEntries }
        let cache = try TemporaryArchiveDirectory()
        var size: UInt64 = 0
        var entries: [(path: String, item: PLzmaSDK.Item, format: FileFormat)] = []
        for index in 0..<count {
            try Task.checkCancellation()
            let item = try decoder.item(at: index)
            guard !item.isDir else { continue }
            guard let path = try? ArchivePath(item.path().description) else { throw ArchiveIndexError.unsafePath }
            guard item.size <= UInt64(limits.maximumExpandedBytes) - size else { throw ArchiveIndexError.expandedSizeLimit }
            size += item.size
            guard Double(size) <= Double(bytes) * limits.maximumExpansionRatio else { throw ArchiveIndexError.expansionRatioLimit }
            guard !path.isMetadata, let format = FormatSniffer.knownFormat(forExtension: (path.value as NSString).pathExtension),
                  format == .pdf || format.isImage else { continue }
            if format.isImage && item.size > limits.maximumPageBytes { throw ArchiveIndexError.pageSizeLimit }
            entries.append((path.value, item, format))
        }
        guard !entries.isEmpty else { throw SevenZipFailure.empty }
        let disk = try cache.url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        if let free = disk.volumeAvailableCapacity, UInt64(max(0, free)) < size + 32 * 1024 * 1024 {
            throw SevenZipFailure.disk
        }
        entries.sort { NaturalPathSort().compare($0.path, $1.path) == .orderedAscending }
        let outputs = try ItemOutStreamArray(capacity: count)
        var books: [(String, URL)] = []
        var folders = [String: URL]()
        var expected: [(URL, UInt64)] = []
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            // Never let archive member names control a path on the filesystem.
            let target: URL
            if entry.format == .pdf {
                target = cache.url.appendingPathComponent("\(index).pdf")
                books.append((entry.path, target))
            } else {
                let parent = (entry.path as NSString).deletingLastPathComponent
                let folder = folders[parent] ?? cache.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
                if folders[parent] == nil {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                    folders[parent] = folder
                    books.append((parent.isEmpty ? first.lastPathComponent : parent, folder))
                }
                target = folder.appendingPathComponent("\(index).\(entry.format.rawValue)")
            }
            try outputs.add(item: entry.item, stream: OutStream(path: PLzmaSDK.Path(target.path)))
            expected.append((target, entry.item.size))
        }
        guard try decoder.extract(itemsToStreams: outputs) else { throw SevenZipFailure.unlock }
        for (file, length) in expected {
            try Task.checkCancellation()
            guard let actual = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  actual == length else { throw SevenZipFailure.unlock }
        }
        let sessions = try books.map { try SevenZipBooks.session(path: $0, url: $1) }
        return SevenZipBooks(directory: cache, sessions: sessions)
    }
}

final class TemporaryArchiveDirectory: Sendable {
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("LocalReader-7Z", isDirectory: true)
    let url = root.appendingPathComponent(UUID().uuidString, isDirectory: true)

    init() throws {
        var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        #if !targetEnvironment(macCatalyst)
        attributes[.protectionKey] = FileProtectionType.complete
        #endif
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
    }
    func clear() { try? FileManager.default.removeItem(at: url) }
    deinit { clear() }
}

struct SevenZipBooks: Sendable {
    let directory: TemporaryArchiveDirectory
    let sessions: [ReaderSession]

    static func session(path: String, url: URL) throws -> ReaderSession {
        try Task.checkCancellation()
        let id = UUID(), sourceID = UUID()
        let pdf = url.pathExtension == "pdf"
        let content: ReaderSessionContent
        let pages: Int
        if pdf {
            guard let doc = CGPDFDocument(url as CFURL), !doc.isEncrypted || doc.isUnlocked, doc.numberOfPages > 0
            else { throw SevenZipFailure.invalid }
            content = .pdf
            pages = doc.numberOfPages
        } else {
            let manifest = try DirectoryIndexer(recursive: false).index(rootURL: url, shelfItemID: id, sourceID: sourceID)
            content = .image(manifest)
            pages = manifest.pages.count
        }
        let title = pdf ? (path as NSString).deletingPathExtension : path
        var item = ShelfItem(id: id, bookmarkData: Data(), originalFileName: path, displayName: title,
                             fileFingerprint: id.uuidString, format: pdf ? .pdf : .unknown,
                             sourceKind: pdf ? .localFile : .imageDirectory, readerKind: pdf ? .pdf : .imagePages,
                             activeSourceID: sourceID, status: .available, createdAt: .now)
        item.totalPages = pages
        let source = ContentSource(id: sourceID, shelfItemID: id, kind: item.sourceKind,
            bookmarkData: nil, secretReference: nil, displayLocation: path, managedRelativePath: nil,
            relativeOutputPath: nil, archiveAccessMode: nil, availability: .available, createdAt: .now, updatedAt: .now)
        return ReaderSession(item: item, source: source, content: content, sourceURL: url, initialPageIndex: 0, isTemporary: true)
    }
}
