import Foundation
import Cunrar

/// One synchronous UnRAR handle per scan. RAR_TEST sends the selected
/// member through the callback without creating files on the device.
final class LockedRAR {
    private let password: String
    private let progress: ArchiveProgress?
    private var remaining = 0
    private var output = Data()
    private var verifying = false

    init(password: String, progress: ArchiveProgress? = nil) {
        self.password = password
        self.progress = progress
    }

    private func receive(_ message: UInt32, pointer: Int, count: Int) -> Int32 {
        guard !Task.isCancelled, let buffer = UnsafeMutableRawPointer(bitPattern: pointer) else { return -1 }
        switch message {
        case UCM_NEEDPASSWORDW.rawValue:
            guard !password.isEmpty, !password.utf8.contains(0), password.unicodeScalars.count < count else { return -1 }
            let destination = buffer.assumingMemoryBound(to: wchar_t.self)
            for (i, scalar) in password.unicodeScalars.enumerated() {
                destination[i] = wchar_t(scalar.value)
            }
            destination[password.unicodeScalars.count] = 0
        case UCM_PROCESSDATA.rawValue:
            guard count >= 0, count <= remaining else { return -1 }
            remaining -= count
            if verifying { return 1 }
            output.append(buffer.assumingMemoryBound(to: UInt8.self), count: count)
            progress?.report(Double(output.count) / Double(max(1, output.count + remaining)))
        default:
            // Never follow another volume or approve a larger dictionary.
            return -1
        }
        return 1
    }

    func entries(in url: URL) throws -> [ArchiveEntryDescriptor] {
        try scan(url, selected: nil)
    }

    func verify(in url: URL, member: ArchiveEntryDescriptor) throws {
        verifying = true
        defer { verifying = false }
        _ = try scan(url, selected: member)
    }

    func data(in url: URL, for member: ArchiveEntryDescriptor) throws -> Data {
        guard member.uncompressedSize >= 0, UInt64(member.uncompressedSize) <= SevenZipSource.memoryLimit else {
            throw SevenZipFailure.memory
        }
        output = Data()
        _ = try scan(url, selected: member)
        return output
    }

    private func scan(_ url: URL, selected: ArchiveEntryDescriptor?) throws -> [ArchiveEntryDescriptor] {
        try Task.checkCancellation()
        let limits = ArchiveLimits.standard
        let file = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard let bytes = file.fileSize, bytes > 0, file.isRegularFile == true, file.isSymbolicLink != true else {
            throw SevenZipFailure.invalid
        }
        var options = RAROpenArchiveDataEx()
        options.OpenMode = UInt32(selected == nil ? RAR_OM_LIST_INCSPLIT : RAR_OM_EXTRACT)
        options.MaxAllocate = UInt32(SevenZipSource.memoryLimit / (1024 * 1024))
        options.UserData = Int(bitPattern: Unmanaged.passUnretained(self).toOpaque())
        options.Callback = { message, context, pointer, count in
            guard let address = UnsafeRawPointer(bitPattern: context) else { return -1 }
            let reader = Unmanaged<LockedRAR>.fromOpaque(address).takeUnretainedValue()
            return reader.receive(message, pointer: pointer, count: count)
        }
        defer { withExtendedLifetime(self) {} }
        var path = url.path.utf8CString
        let handle = path.withUnsafeMutableBufferPointer { buffer in
            options.ArcName = buffer.baseAddress
            return RAROpenArchiveEx(&options)
        }
        guard let handle else { throw SevenZipFailure.unlock }
        defer { RARCloseArchive(handle) }
        guard options.Flags & UInt32(ROADF_VOLUME) == 0 else { throw SevenZipFailure.invalid }

        var entries = [ArchiveEntryDescriptor]()
        var names = Set<String>()
        var total: UInt64 = 0
        var count = 0
        while true {
            try Task.checkCancellation()
            var header = RARHeaderDataEx()
            let status = RARReadHeaderEx(handle, &header)
            if status == ERAR_END_ARCHIVE { break }
            guard status == ERAR_SUCCESS else { throw SevenZipFailure.unlock }
            count += 1
            guard count <= limits.maximumEntryCount else { throw ArchiveIndexError.tooManyEntries }
            guard header.Flags & UInt32(RHDF_SPLITBEFORE | RHDF_SPLITAFTER) == 0 else { throw SevenZipFailure.invalid }
            guard header.RedirType == 0 else { throw ArchiveIndexError.symbolicLink }
            let size = UInt64(header.UnpSizeHigh) << 32 | UInt64(header.UnpSize)
            let packed = UInt64(header.PackSizeHigh) << 32 | UInt64(header.PackSize)
            guard size <= UInt64(limits.maximumExpandedBytes) - total, packed <= UInt64(bytes) else {
                throw ArchiveIndexError.expandedSizeLimit
            }
            total += size
            guard Double(total) <= Double(bytes) * limits.maximumExpansionRatio else {
                throw ArchiveIndexError.expansionRatioLimit
            }
            let name = try withUnsafeBytes(of: &header.FileNameW) { raw -> String in
                let values = raw.bindMemory(to: UInt32.self)
                guard let end = values.firstIndex(of: 0), end < values.count - 1 else { throw ArchiveIndexError.unsafePath }
                return String(decoding: values.prefix(end), as: UTF32.self)
            }
            guard let path = try? ArchivePath(name) else { throw ArchiveIndexError.unsafePath }
            if header.Flags & UInt32(RHDF_DIRECTORY) == 0, !path.isMetadata,
               let format = FormatSniffer.knownFormat(forExtension: (name as NSString).pathExtension),
               format.isImage || format == .pdf {
                guard names.insert(path.value).inserted else { throw SevenZipFailure.invalid }
                if format.isImage && size > limits.maximumPageBytes { throw ArchiveIndexError.pageSizeLimit }
                let entry = ArchiveEntryDescriptor(path: path.value, compressedSize: Int64(packed),
                                                   uncompressedSize: Int64(size), checksum: header.FileCRC, kind: .file,
                                                   encrypted: header.Flags & UInt32(RHDF_ENCRYPTED) != 0)
                if let selected, selected.path == entry.path {
                    guard entry == selected else { throw SevenZipFailure.invalid }
                    remaining = Int(size)
                    progress?.startExtraction()
                    let result = RARProcessFile(handle, RAR_TEST, nil, nil)
                    try Task.checkCancellation()
                    guard result == ERAR_SUCCESS, remaining == 0 else { throw SevenZipFailure.unlock }
                    return []
                }
                entries.append(entry)
            }
            guard RARProcessFile(handle, RAR_SKIP, nil, nil) == ERAR_SUCCESS else { throw SevenZipFailure.unlock }
        }
        guard selected == nil else { throw SevenZipFailure.invalid }
        guard !entries.isEmpty else { throw SevenZipFailure.empty }
        return entries.sorted { NaturalPathSort().compare($0.path, $1.path) == .orderedAscending }
    }
}
