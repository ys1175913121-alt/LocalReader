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
        try Task.checkCancellation()
        guard let handle = archive_read_new() else { throw ComicArchiveError.unsupported }
        defer { archive_read_free(handle) }
        archive_read_support_format_rar(handle)
        archive_read_support_format_rar5(handle)
        archive_read_support_format_7zip(handle)
        archive_read_support_format_tar(handle)
        archive_read_support_filter_gzip(handle)
        archive_read_support_filter_bzip2(handle)
        archive_read_support_filter_xz(handle)
        let result = url.withUnsafeFileSystemRepresentation { archive_read_open_filename(handle, $0, 65536) }
        guard result == 0 else { throw ComicArchiveError.unsupported }
        let limits = ArchiveLimits.standard
        let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        var total: Int64 = 0
        var count = 0
        while true {
            try Task.checkCancellation()
            var raw: OpaquePointer?
            let status = archive_read_next_header(handle, &raw)
            if status == 1 { return } // ARCHIVE_EOF
            guard let raw else { throw ComicArchiveError.corrupt }
            guard archive_entry_is_encrypted(raw) == 0 else { throw ComicArchiveError.encrypted }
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
                uncompressedSize: size, checksum: 0, kind: .file, indexByName: true)
            if try visit(handle, entry) { return }
        }
    }
}
