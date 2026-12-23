import Foundation

enum ComicArchiveError: LocalizedError {
    case encrypted, unsupported, corrupt, invalidName

    var errorDescription: String? {
        switch self {
        case .encrypted: L10n.text("暂不支持加密压缩包，请先解密后再导入。")
        case .unsupported: L10n.text("无法打开压缩包。请确认是完整的单卷 RAR、7Z 或 TAR 图片包，且未加密。")
        case .corrupt: L10n.text("压缩包不完整或使用了不支持的压缩方式。请检查文件是否完整、是否分卷或加密。")
        case .invalidName: L10n.text("压缩包内有无法识别的文件名，请用 UTF-8 文件名重新打包。")
        }
    }
}

/// ZIP keeps its random-access reader. Other formats are scanned in one pass,
/// never materializing archive paths as files on disk.
struct ComicArchiveReader: ArchiveReading {
    private let zip = ZIPFoundationArchiveReader()
    private let window: SolidPageWindow?
    init(reuseDecoder: Bool = false) { window = reuseDecoder ? SolidPageWindow() : nil }

    private func usesZIP(_ url: URL) -> Bool {
        let type = FormatSniffer.knownFormat(forExtension: url.pathExtension)
        return type == .zip || type == .cbz || type == nil
    }

    func entries(in archiveURL: URL) throws -> [ArchiveEntryDescriptor] {
        if usesZIP(archiveURL) { return try zip.entries(in: archiveURL) }
        var entries: [ArchiveEntryDescriptor] = []
        try scan(archiveURL) { _, entry in
            entries.append(entry)
            return false
        }
        return entries
    }

    func prefix(of entryPath: String, in archiveURL: URL, byteCount: Int) throws -> Data {
        if usesZIP(archiveURL) {
            return try zip.prefix(of: entryPath, in: archiveURL, byteCount: byteCount)
        }
        var prefix = Data()
        try read(entryPath, from: archiveURL, limit: max(0, byteCount)) { prefix.append($0) }
        return prefix
    }

    func stream(entryPath: String, from archiveURL: URL, consumer: @Sendable (Data) throws -> Void) throws {
        if usesZIP(archiveURL) {
            try zip.stream(entryPath: entryPath, from: archiveURL, consumer: consumer)
        } else if let window {
            try window.stream(entryPath, url: archiveURL, consumer: consumer)
        } else {
            try read(entryPath, from: archiveURL, limit: nil, consumer: consumer)
        }
    }

    private func read(_ path: String, from url: URL, limit: Int?, consumer: (Data) throws -> Void) throws {
        var found = false
        try scan(url) { handle, entry in
            guard entry.path == path else { return false }
            found = true
            var remaining = min(limit ?? Int.max, Int(entry.uncompressedSize))
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while remaining > 0 {
                try Task.checkCancellation()
                let n = buffer.withUnsafeMutableBytes {
                    archive_read_data(handle, $0.baseAddress, min($0.count, remaining))
                }
                guard n > 0 else { throw ComicArchiveError.corrupt }
                try consumer(Data(buffer.prefix(n)))
                remaining -= n
            }
            if limit == nil {
                var byte: UInt8 = 0
                guard archive_read_data(handle, &byte, 1) == 0 else { throw ComicArchiveError.corrupt }
            }
            return true
        }
        guard found else { throw ArchiveReadError.missingEntry(path) }
    }

    private func scan(_ url: URL, visit: (OpaquePointer, ArchiveEntryDescriptor) throws -> Bool) throws {
        let cursor = try ComicCursor(url: url)
        while let entry = try cursor.next() {
            if try visit(cursor.handle, entry) { return }
        }
    }
}

/// One bounded, read-only pass through physical archive order. Access is
/// confined to the caller, or to the lock in SolidPageWindow.
final class ComicCursor {
    let handle: OpaquePointer
    private let zip: Bool
    private let fileSize: Int
    private let limits = ArchiveLimits.standard
    private var total: Int64 = 0
    private var count = 0

    init(url: URL, zip: Bool = false, password: String = "") throws {
        try Task.checkCancellation()
        fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard let reader = archive_read_new() else { throw ComicArchiveError.unsupported }
        handle = reader
        self.zip = zip
        if zip {
            guard archive_read_support_format_zip_seekable(reader) == 0 else { throw ComicArchiveError.unsupported }
            if !password.isEmpty {
                guard !password.utf8.contains(0), archive_read_add_passphrase(reader, password) == 0 else {
                    throw SevenZipFailure.unlock
                }
            }
        } else {
            archive_read_support_format_rar(reader)
            archive_read_support_format_rar5(reader)
            archive_read_support_format_7zip(reader)
            archive_read_support_format_tar(reader)
            archive_read_support_filter_gzip(reader)
            archive_read_support_filter_bzip2(reader)
            archive_read_support_filter_xz(reader)
        }
        let result = url.withUnsafeFileSystemRepresentation { archive_read_open_filename(reader, $0, 65536) }
        guard result == 0 else { throw ComicArchiveError.corrupt }
    }

    deinit { archive_read_free(handle) }

    func next() throws -> ArchiveEntryDescriptor? {
        while true {
            try Task.checkCancellation()
            var raw: OpaquePointer?
            let status = archive_read_next_header(handle, &raw)
            if status == 1 { return nil } // ARCHIVE_EOF
            guard let raw else { throw ComicArchiveError.corrupt }
            guard zip || archive_entry_is_encrypted(raw) == 0 else { throw ComicArchiveError.encrypted }
            guard status == 0 else { throw ComicArchiveError.corrupt }
            count += 1
            guard count <= limits.maximumEntryCount else { throw ArchiveIndexError.tooManyEntries }
            guard archive_entry_hardlink(raw) == nil, archive_entry_symlink(raw) == nil else {
                throw ArchiveIndexError.symbolicLink
            }
            let type = archive_entry_filetype(raw)
            if type == 0o040000 { continue }
            guard type == 0o100000 else { throw ArchiveIndexError.unsafePath }
            guard let pointer = archive_entry_pathname_utf8(raw) ?? archive_entry_pathname(raw),
                  var name = String(validatingCString: pointer) else { throw ComicArchiveError.invalidName }
            while name.hasPrefix("./") { name.removeFirst(2) }
            guard let path = try? ArchivePath(name) else { throw ArchiveIndexError.unsafePath }
            let size = archive_entry_size(raw)
            guard size >= 0, size <= limits.maximumPageBytes else { throw ArchiveIndexError.pageSizeLimit }
            total += size
            guard total <= limits.maximumExpandedBytes else { throw ArchiveIndexError.expandedSizeLimit }
            // Solid archives do not expose a meaningful compressed size per file.
            guard Double(total) <= Double(max(fileSize, 1)) * limits.maximumExpansionRatio else {
                throw ArchiveIndexError.expansionRatioLimit
            }
            let entry = ArchiveEntryDescriptor(path: path.value, compressedSize: size,
                uncompressedSize: size, checksum: 0, kind: .file, indexByName: true,
                encrypted: zip && archive_entry_is_encrypted(raw) != 0)
            return entry
        }
    }

    func consume(_ entry: ArchiveEntryDescriptor, progress: ArchiveProgress? = nil,
                 _ sink: (Data) throws -> Void) throws {
        var buffer = [UInt8](repeating: 0, count: 65536)
        var remaining = entry.uncompressedSize
        while true {
            try Task.checkCancellation()
            let n = buffer.withUnsafeMutableBytes { archive_read_data(handle, $0.baseAddress, $0.count) }
            guard n >= 0, n <= remaining else { throw SevenZipFailure.unlock }
            if n == 0 {
                guard remaining == 0 else { throw SevenZipFailure.unlock }
                return
            }
            remaining -= Int64(n)
            try sink(Data(buffer.prefix(n)))
            progress?.report(1 - Double(remaining) / Double(entry.uncompressedSize))
        }
    }
}

/// Retain one decoder between page turns. Buffer only the next three small
/// images (16 MiB total). Seeking backwards outside this window needs a new pass.
final class SolidPageWindow: @unchecked Sendable {
    private let lock = NSLock()
    private var cursor: ComicCursor?
    private var identity: String?
    private var passed = Set<String>()
    private var pending: [String: Data] = [:]
    private var held: ArchiveEntryDescriptor?
    private var passes = 0
    var scanCount: Int { lock.withLock { passes } }

    private func reset() {
        cursor = nil
        pending.removeAll()
        passed.removeAll()
        held = nil
    }

    func stream(_ path: String, url: URL, consumer: (Data) throws -> Void) throws {
        try lock.withLock {
            try Task.checkCancellation()
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let key = [url.path, String(describing: attributes[.systemFileNumber]),
                       String(describing: attributes[.size]),
                       String((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)].joined(separator: "|")
            if identity != key { reset(); identity = key }
            if let data = pending.removeValue(forKey: path) { try consumer(data); return }
            if passed.contains(path) { reset() }
            do {
                if cursor == nil {
                    cursor = try ComicCursor(url: url)
                    passes += 1
                }
                guard let cursor else { throw ComicArchiveError.corrupt }
                while let entry = try held ?? cursor.next() {
                    held = nil
                    passed.insert(entry.path)
                    if entry.path != path { continue }
                    try cursor.consume(entry, consumer)
                    // A later corrupt member must not invalidate the requested page.
                    do { try prefetch(cursor) } catch { reset() }
                    try Task.checkCancellation()
                    return
                }
                throw ArchiveReadError.missingEntry(path)
            } catch {
                reset()
                throw error
            }
        }
    }

    private func prefetch(_ cursor: ComicCursor) throws {
        var room = 16 * 1024 * 1024 - pending.values.reduce(0) { $0 + $1.count }
        while pending.count < 3, let entry = try cursor.next() {
            guard entry.uncompressedSize <= room,
                  FormatSniffer.knownFormat(forExtension: (entry.path as NSString).pathExtension)?.isImage == true
            else { held = entry; break }
            var data = Data()
            try cursor.consume(entry) { data.append($0) }
            passed.insert(entry.path)
            room -= data.count
            pending[entry.path] = data
        }
    }
}
