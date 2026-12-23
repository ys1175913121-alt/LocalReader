import Foundation
import CoreGraphics
import PLzmaSDK
import ImageIO

enum SevenZipFailure: LocalizedError, Equatable {
    case missing(Int), missingWide(Int), incomplete, invalid, unlock, empty, disk, memory, unreadable
    case lockedPDF, damagedPDF

    var errorDescription: String? {
        switch self {
        case .missing(let number):
            L10n.text("无法读取分卷 %@。请检查文件是否齐全，或选择整个文件夹授权访问。", String(format: ".%03d", number))
        case .missingWide(let number):
            L10n.text("无法读取分卷 %@。请检查文件是否齐全，或选择整个文件夹授权访问。", String(format: ".%04d", number))
        case .incomplete: L10n.text("分卷不完整。请检查末卷是否下载完成、是否还有后续分卷，或选择所在文件夹授权。")
        case .memory: L10n.text("解压内容超出隐私阅读的内存上限。请使用较小的压缩包。")
        case .unreadable: L10n.text("没有可打开的书籍。请检查 PDF 是否损坏或另设了密码。")
        case .lockedPDF: L10n.text("PDF 另设了打开密码")
        case .damagedPDF: L10n.text("PDF 损坏或没有页面")
        case .invalid: L10n.text("分卷不完整或格式错误，请检查原文件。")
        case .unlock: L10n.text("密码错误或压缩包损坏，请核对后重试。")
        case .empty: L10n.text("压缩包中没有可阅读的 PDF 或图片。")
        case .disk: L10n.text("临时空间不足，请释放空间后重试。")
        }
    }
}

// Keep credentials only for the lifetime of this open archive. Reopen a
// fresh decoder per selection, so aborting one extraction cannot poison the next.
struct SevenZipCatalogue: Sendable {
    struct Book: Identifiable, Sendable, Equatable {
        let id: Int
        let title: String
        let isPDF: Bool
        let bytes: UInt64
        let entries: [Int]
    }

    let books: [Book]
    fileprivate let source: SevenZipSource
    private let password: String
    private let paged: PagedArchive?

    init(books: [Book], source: SevenZipSource, password: String, paged: PagedArchive? = nil) {
        self.books = books
        self.source = source
        self.password = password
        self.paged = paged
    }
    var hasPassword: Bool { !password.isEmpty }
    func remember(for id: UUID) async throws { try await ArchiveKeychain.save(password, id: id) }

    func read(_ book: Book, isPrivate: Bool, progress: ArchiveProgress) async throws -> SevenZipBooks {
        guard books.contains(book) else { throw SevenZipFailure.invalid }
        if let paged { return try await paged.open(book, isPrivate: isPrivate, progress: progress) }
        return try await source.extractSelection(password: password, isPrivate: isPrivate,
                                                 selection: book, progress: progress)
    }
}

final class ArchiveProgress: DecoderDelegate, @unchecked Sendable {
    let start = Date()
    private let lock = NSLock()
    private var value: Double?
    private var active = false
    var fraction: Double? { lock.withLock { value } }

    func startExtraction() { lock.withLock { active = true } }
    func decoder(decoder: PLzmaSDK.Decoder, path: String, progress: Double) {
        report(progress)
    }
    func report(_ progress: Double) {
        lock.withLock {
            guard active, progress.isFinite else { return }
            value = min(1, max(value ?? 0, progress))
        }
    }
}

struct SevenZipSource: Identifiable, Sendable {
    let id = UUID()
    let first: URL
    let grants: [URL]
    var lastKnownPart = 0
    var isZIP: Bool { ["zip", "cbz"].contains(first.pathExtension.lowercased()) }
    var isRAR: Bool { ["rar", "cbr"].contains(first.pathExtension.lowercased()) }
    var split: Bool { ["001", "0001"].contains(first.pathExtension) }

    static func single(_ url: URL) -> Bool { ["7z", "cb7"].contains(url.pathExtension.lowercased()) }

    static func partBase(_ file: URL) -> URL? {
        let ext = file.pathExtension
        guard (3...4).contains(ext.utf8.count), ext.utf8.allSatisfy({ (48...57).contains($0) }),
              ext.contains(where: { $0 != "0" }), single(file.deletingPathExtension()) else { return nil }
        return file.deletingPathExtension().standardizedFileURL
    }

    static func parts(_ files: [URL]) -> Self? {
        guard let file = files.first, let base = partBase(file),
              files.allSatisfy({ partBase($0) == base }) else { return nil }
        let widths = Set(files.compactMap { file -> Int? in
            guard let n = Int(file.pathExtension), n < 1000 else { return nil }
            return file.pathExtension.count
        })
        guard widths.count <= 1 else { return nil }
        let suffix = widths.first == 3 ? "001" : "0001"
        return Self(first: files.first { $0.pathExtension == suffix } ?? base.appendingPathExtension(suffix),
                    grants: files, lastKnownPart: files.compactMap { Int($0.pathExtension) }.max() ?? 0)
    }

    static func groups(_ files: [URL], folder: URL? = nil) -> [Self] {
        let partsOnly = files.filter { partBase($0) != nil }
        let groups = Dictionary(grouping: partsOnly) { $0.deletingPathExtension().standardizedFileURL }
        return groups.values.flatMap { files -> [[URL]] in
            // Above 999 both schemes share names. Never attach a shared tail
            // to a set when two first volumes have the same base name.
            if parts(files) != nil { return [files] }
            return [files.filter { $0.pathExtension.count == 3 },
                    files.filter { $0.pathExtension.hasPrefix("0") && $0.pathExtension.count == 4 }]
        }.compactMap { files -> Self? in
            guard let set = parts(files) else { return nil }
            guard let folder else { return set }
            return Self(first: set.first, grants: [folder], lastKnownPart: set.lastKnownPart)
        }.sorted { NaturalPathSort().compare($0.first.path, $1.first.path) == .orderedAscending }
    }

    // Search direct children only. The ordinary importer owns the directory tree.
    static func scan(_ url: URL) -> (sets: [Self], mixed: Bool) {
        SecurityScope.system.withAccess(to: url) { root in
            guard let files = try? FileManager.default.contentsOfDirectory(at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            else { return ([], false) }
            let candidates = files.filter {
                guard partBase($0) != nil,
                      let flags = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                return flags.isRegularFile == true && flags.isSymbolicLink != true
            }
            return (groups(candidates, folder: root), candidates.count != files.count)
        }
    }

    static func folder(_ url: URL, matching name: String? = nil) -> Self? {
        let result = scan(url)
        if let name { return result.sets.first { $0.first.lastPathComponent == name } }
        return result.sets.count == 1 && !result.mixed ? result.sets.first : nil
    }

    // A short last part and an absent next part can look identical. Only name
    // a missing segment when there is evidence for it (or the first is absent).
    private func unavailable(_ n: Int) -> SevenZipFailure {
        if !split { return .invalid }
        let missing: SevenZipFailure = first.pathExtension.count == 4 ? .missingWide(n) : .missing(n)
        if n == 1 || n <= lastKnownPart { return missing }
        let parent = first.deletingLastPathComponent()
        if let files = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil),
           files.contains(where: {
               guard Self.partBase($0) == Self.partBase(first), let number = Int($0.pathExtension), number > n else { return false }
               return number >= 1000 || $0.pathExtension.count == first.pathExtension.count
           }) {
            return missing
        }
        return .incomplete
    }

    func volumes() throws -> (urls: [URL], bytes: UInt64) {
        var parts: [URL] = []
        var total: UInt64 = 0
        var required: UInt64 = 32
        let urls = Dictionary(grants.map { ($0.standardizedFileURL.path, $0) }, uniquingKeysWith: { a, _ in a })
        repeat {
            try Task.checkCancellation()
            let n = parts.count + 1
            guard n <= 9999 else { throw SevenZipFailure.invalid }
            let base = first.deletingPathExtension()
            if n == 1000 {
                let other = base.appendingPathExtension(first.pathExtension == "001" ? "0001" : "001")
                guard !FileManager.default.fileExists(atPath: other.path) else { throw SevenZipFailure.invalid }
            }
            let path = n == 1 ? first : base.appendingPathExtension(String(format: "%0*d", first.pathExtension.count, n))
            let url = urls[path.standardizedFileURL.path] ?? path
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0, let handle = try? FileHandle(forReadingFrom: url)
            else { throw unavailable(n) }
            defer { try? handle.close() }
            if n == 1 {
                guard let data = try handle.read(upToCount: 32), data.count == 32,
                      data.starts(with: [0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c]) else { throw SevenZipFailure.invalid }
                // 7z signature header: CRC32 at bytes 8...11 covers the next 20 bytes.
                let expected = data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self)) }
                var crc = UInt32.max
                for byte in data[12..<32] {
                    crc ^= UInt32(byte)
                    for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 0 ? 0 : 0xedb88320) }
                }
                guard ~crc == expected else { throw SevenZipFailure.invalid }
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
        if isZIP || isRAR { return 1 }
        return try volumes().urls.count
    }

    func preview(password: String, verifyingImport progress: ArchiveProgress? = nil) async throws -> SevenZipCatalogue {
        if isZIP || isRAR {
            let archive = try PagedArchive(source: self, password: password, verifyForImport: progress != nil)
            return SevenZipCatalogue(books: archive.books, source: self, password: password, paged: archive)
        }
        return try await withDecoder(password: password, progress: progress) { decoder, bytes in
            let catalogue = try index(decoder, bytes: bytes)
            // An unencrypted table of contents does not prove that the password
            // works. Test one encrypted member without writing out the collection.
            if let progress, let probe = catalogue.entries.filter({ $0.item.encrypted && $0.item.size > 0 })
                .min(by: { $0.item.index < $1.item.index }) {
                progress.startExtraction()
                guard !password.isEmpty, try decoder.test(items: ItemArray(items: [probe.item])) else {
                    throw SevenZipFailure.unlock
                }
            }
            return SevenZipCatalogue(books: catalogue.books, source: self, password: password)
        }
    }

    #if DEBUG
    // The regression suite also verifies full-set error isolation.
    func open(password: String, isPrivate: Bool = false) async throws -> SevenZipBooks {
        try await extractSelection(password: password, isPrivate: isPrivate, selection: nil, progress: ArchiveProgress())
    }
    #endif

    fileprivate func extractSelection(password: String, isPrivate: Bool,
                                       selection: SevenZipCatalogue.Book?, progress: ArchiveProgress) async throws -> SevenZipBooks {
        try await withDecoder(password: password, progress: progress) { decoder, bytes in
            let index = try index(decoder, bytes: bytes)
            let entries: [Entry]
            if let selection {
                guard index.books.contains(selection) else { throw SevenZipFailure.invalid }
                entries = selection.entries.map { index.entries[$0] }
            } else {
                entries = index.entries
            }
            return try extract(decoder, entries: entries, isPrivate: isPrivate, progress: progress)
        }
    }

    private func withDecoder<T: Sendable>(password: String, progress: ArchiveProgress?,
        body: (PLzmaSDK.Decoder, UInt64) throws -> T) async throws -> T {
        let scopes = grants.filter { $0.startAccessingSecurityScopedResource() }
        defer { scopes.forEach { $0.stopAccessingSecurityScopedResource() } }
        let set = try volumes()
        do {
            // PLzmaSDK opens all streams together. Map large sets read-only
            // so the descriptor count stays bounded without a joined copy.
            let streams = try set.urls.map { url -> InStream in
                try Task.checkCancellation()
                if set.urls.count > 64 {
                    return try InStream(dataNoCopy: Data(contentsOf: url, options: .alwaysMapped))
                }
                return try InStream(path: PLzmaSDK.Path(url.path))
            }
            let decoder = try PLzmaSDK.Decoder(stream: InStream(streams: streams), fileType: .sevenZ, delegate: progress)
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                if !password.isEmpty { try decoder.setPassword(password) }
                guard try decoder.open() else { throw SevenZipFailure.unlock }
                let result = try body(decoder, set.bytes)
                try Task.checkCancellation()
                return result
            } onCancel: { try? decoder.abort() }
        } catch where Task.isCancelled {
            throw CancellationError()
        } catch is PLzmaSDK.Exception {
            try Task.checkCancellation()
            throw SevenZipFailure.unlock
        }
    }

    static var memoryLimit: UInt64 {
        min(512 * 1024 * 1024, ProcessInfo.processInfo.physicalMemory / 24)
    }

    private typealias Entry = (path: String, item: PLzmaSDK.Item, format: FileFormat)

    private func index(_ decoder: PLzmaSDK.Decoder, bytes: UInt64) throws
        -> (entries: [Entry], books: [SevenZipCatalogue.Book]) {
        let limits = ArchiveLimits.standard
        let count = try decoder.count()
        guard count <= limits.maximumEntryCount else { throw ArchiveIndexError.tooManyEntries }
        var size: UInt64 = 0
        var entries = [Entry]()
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
        entries.sort {
            let order = NaturalPathSort().compare($0.path, $1.path)
            return order == .orderedSame ? $0.item.index < $1.item.index : order == .orderedAscending
        }
        return (entries, try grouped(entries.map { ($0.path, $0.item.size, $0.format) }))
    }

    func grouped(_ entries: [(path: String, size: UInt64, format: FileFormat)]) throws -> [SevenZipCatalogue.Book] {
        var groups: [[Int]] = []
        var folders: [String: Int] = [:]
        for (i, entry) in entries.enumerated() {
            try Task.checkCancellation()
            if entry.format == .pdf { groups.append([i]); continue }
            let parent = (entry.path as NSString).deletingLastPathComponent
            if let position = folders[parent] { groups[position].append(i) }
            else { folders[parent] = groups.count; groups.append([i]) }
        }
        return groups.map { indices -> SevenZipCatalogue.Book in
            let firstIndex = indices[0]
            let entry = entries[firstIndex]
            let pdf = entry.format == .pdf
            let path = entry.path as NSString
            let title = pdf ? path.deletingPathExtension : path.deletingLastPathComponent
            return .init(id: firstIndex, title: title.isEmpty ? first.lastPathComponent : title,
                         isPDF: pdf, bytes: indices.reduce(0) { $0 + entries[$1].size }, entries: indices)
        }
    }

    private func extract(_ decoder: PLzmaSDK.Decoder, entries: [Entry],
                         isPrivate: Bool, progress: ArchiveProgress) throws -> SevenZipBooks {
        let outputSize = entries.reduce(UInt64(0)) { $0 + $1.item.size }
        // Private streams never get a filesystem destination. Allow for the
        // decoder's buffers and the copy retained by the reader at peak usage.
        let cache: TemporaryArchiveDirectory?
        if isPrivate {
            guard outputSize <= Self.memoryLimit else { throw SevenZipFailure.memory }
            cache = nil
        } else {
            let directory = try TemporaryArchiveDirectory()
            let disk = try directory.url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
            if let free = disk.volumeAvailableCapacity, UInt64(max(0, free)) < outputSize + 32 * 1024 * 1024 {
                throw SevenZipFailure.disk
            }
            cache = directory
        }
        let root = cache?.url ?? URL(string: "reader-memory://session/")!
        let outputs = try ItemOutStreamArray(capacity: PLzmaSDK.Size(entries.count))
        var books: [(String, URL)] = []
        var folders = [String: URL]()
        var expected: [(URL, UInt64, OutStream?)] = []
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            // Never let archive member names control a path on the filesystem.
            let target: URL
            if entry.format == .pdf {
                target = root.appendingPathComponent("\(index).pdf")
                books.append((entry.path, target))
            } else {
                let parent = (entry.path as NSString).deletingLastPathComponent
                let folder = folders[parent] ?? root.appendingPathComponent(UUID().uuidString, isDirectory: true)
                if folders[parent] == nil {
                    if !isPrivate { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false) }
                    folders[parent] = folder
                    books.append((parent.isEmpty ? first.lastPathComponent : parent, folder))
                }
                target = folder.appendingPathComponent("\(index).\(entry.format.rawValue)")
            }
            let stream = try isPrivate ? OutStream() : OutStream(path: PLzmaSDK.Path(target.path))
            try outputs.add(item: entry.item, stream: stream)
            expected.append((target, entry.item.size, isPrivate ? stream : nil))
        }
        try Task.checkCancellation()
        progress.startExtraction()
        guard try decoder.extract(itemsToStreams: outputs) else { throw SevenZipFailure.unlock }
        var memory = [URL: Data]()
        var pages = [URL: [URL]]()
        for (file, length, stream) in expected {
            try Task.checkCancellation()
            if let stream {
                let data = try stream.copyContent()
                guard data.count == length else { throw SevenZipFailure.unlock }
                memory[file] = data
                if file.pathExtension != "pdf" { pages[file.deletingLastPathComponent(), default: []].append(file) }
            } else {
                guard let actual = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      actual == length else { throw SevenZipFailure.unlock }
            }
        }
        var sessions: [ReaderSession] = []
        var skipped: [SevenZipBooks.Skipped] = []
        for (path, url) in books {
            do {
                let session = try SevenZipBooks.session(path: path, url: url, memory: memory, pages: pages[url])
                sessions.append(session)
            } catch let issue as SevenZipFailure where issue == .lockedPDF || issue == .damagedPDF {
                skipped.append(.init(path: path, reason: issue))
            }
        }
        guard !sessions.isEmpty else {
            if skipped.allSatisfy({ $0.reason == .lockedPDF }) { throw SevenZipFailure.lockedPDF }
            if skipped.allSatisfy({ $0.reason == .damagedPDF }) { throw SevenZipFailure.damagedPDF }
            throw SevenZipFailure.unreadable
        }
        return SevenZipBooks(directory: cache, sessions: sessions, skipped: skipped,
                             images: memory.filter { $0.key.pathExtension != "pdf" })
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
    struct Skipped: Sendable {
        let path: String
        let reason: SevenZipFailure
    }
    let directory: TemporaryArchiveDirectory?
    let sessions: [ReaderSession]
    let skipped: [Skipped]
    let images: [URL: Data]

    var pageLoader: (any ImagePageLoading)? = nil

    var loader: any ImagePageLoading {
        if let pageLoader { return pageLoader }
        if directory == nil { return PrivateArchivePages(images: images) }
        return UnifiedImagePageLoader(archiveCache: nil)
    }

    static func session(path: String, url: URL, memory: [URL: Data], pages urls: [URL]?, pageSizes: [URL: Int64] = [:]) throws -> ReaderSession {
        try Task.checkCancellation()
        let id = UUID(), sourceID = UUID()
        let pdf = url.pathExtension == "pdf"
        let content: ReaderSessionContent
        let pages: Int
        if pdf {
            let document: CGPDFDocument?
            if let bytes = memory[url] {
                document = CGDataProvider(data: bytes as CFData).flatMap { CGPDFDocument($0) }
            } else {
                document = CGPDFDocument(url as CFURL)
            }
            guard let doc = document else { throw SevenZipFailure.damagedPDF }
            guard !doc.isEncrypted || doc.isUnlocked else { throw SevenZipFailure.lockedPDF }
            guard doc.numberOfPages > 0 else { throw SevenZipFailure.damagedPDF }
            content = .pdf
            pages = doc.numberOfPages
        } else if let urls {
            let records = try urls.enumerated().map { index, file -> PageRecord in
                try Task.checkCancellation()
                guard let bytes = pageSizes[file] ?? memory[file].map({ Int64($0.count) }),
                      let format = FormatSniffer.knownFormat(forExtension: file.pathExtension)
                else { throw SevenZipFailure.invalid }
                return PageRecord(id: file.absoluteString, shelfItemID: id, sourceID: sourceID,
                                  pageIndex: index, relativePath: file.lastPathComponent, chapterPath: nil,
                                  mediaType: format, byteCount: bytes, pixelWidth: nil, pixelHeight: nil,
                                  sourceLocator: file.lastPathComponent, modifiedAt: nil, checksum: nil)
            }
            pages = records.count
            content = .image(PageManifest(shelfItemID: id, sourceID: sourceID, revision: 1,
                sourceFingerprint: id.uuidString, pages: records, skippedCount: 0, generatedAt: .now))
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
        return ReaderSession(item: item, source: source, content: content, sourceURL: url, initialPageIndex: 0, isTemporary: true, embeddedPDF: memory[url])
    }
}

private struct PrivateArchivePages: ImagePageLoading {
    let images: [URL: Data]

    func loadPage(rootURL: URL, page: PageRecord, targetPixelSize: CGSize) async throws -> ReaderPageImage {
        try Task.checkCancellation()
        guard let bytes = images[rootURL.appendingPathComponent(page.sourceLocator)],
              let source = CGImageSourceCreateWithData(bytes as CFData, nil)
        else { throw DirectoryImageLoadingError.invalidImage }
        return try ImagePageDecoder.thumbnail(source: source, targetPixelSize: targetPixelSize)
    }
}
