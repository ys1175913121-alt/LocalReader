import Foundation
import ZIPFoundation

enum ArchiveReadError: LocalizedError, Equatable, Sendable {
    case unreadableArchive
    case missingEntry(String)
    case invalidEntrySize(String)
    case unreadableEntry(String)

    var errorDescription: String? {
        switch self {
        case .unreadableArchive:
            L10n.text("无法读取这个压缩包。")
        case .missingEntry:
            L10n.text("压缩包中的页面已经不存在。")
        case .invalidEntrySize:
            L10n.text("压缩包中的文件大小无效。")
        case .unreadableEntry:
            L10n.text("无法读取压缩包中的文件。")
        }
    }
}

struct ZIPFoundationArchiveReader: ArchiveReading {
    func entries(in archiveURL: URL) throws -> [ArchiveEntryDescriptor] {
        let archive = try open(archiveURL)
        var descriptors: [ArchiveEntryDescriptor] = []
        for entry in archive {
            try Task.checkCancellation()
            let kind: ArchiveEntryKind = switch entry.type {
            case .file: .file
            case .directory: .directory
            case .symlink: .symbolicLink
            }
            descriptors.append(ArchiveEntryDescriptor(
                path: entry.path,
                compressedSize: try checkedSize(
                    entry.compressedSize,
                    entryPath: entry.path
                ),
                uncompressedSize: try checkedSize(
                    entry.uncompressedSize,
                    entryPath: entry.path
                ),
                checksum: entry.checksum,
                kind: kind
            ))
        }
        return descriptors
    }

    func prefix(
        of entryPath: String,
        in archiveURL: URL,
        byteCount: Int
    ) throws -> Data {
        let archive = try open(archiveURL)
        let entry = try findEntry(entryPath, in: archive)
        let accumulator = PrefixAccumulator(capacity: max(0, byteCount))

        guard byteCount > 0 else { return Data() }

        do {
            _ = try archive.extract(entry, bufferSize: 64 * 1024) { data in
                try Task.checkCancellation()
                if accumulator.append(data) {
                    throw PrefixComplete()
                }
            }
        } catch is PrefixComplete {
            return accumulator.data
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ArchiveReadError.unreadableEntry(entryPath)
        }
        return accumulator.data
    }

    func stream(
        entryPath: String,
        from archiveURL: URL,
        consumer: @Sendable (Data) throws -> Void
    ) throws {
        let archive = try open(archiveURL)
        let entry = try findEntry(entryPath, in: archive)

        do {
            _ = try archive.extract(entry, bufferSize: 64 * 1024) { data in
                try Task.checkCancellation()
                do {
                    try consumer(data)
                } catch {
                    throw ConsumerFailure(underlying: error)
                }
            }
        } catch let failure as ConsumerFailure {
            throw failure.underlying
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ArchiveReadError.unreadableEntry(entryPath)
        }
    }

    private func open(_ archiveURL: URL) throws -> Archive {
        do {
            return try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw ArchiveReadError.unreadableArchive
        }
    }

    private func findEntry(_ path: String, in archive: Archive) throws -> Entry {
        guard let entry = archive[path] else {
            throw ArchiveReadError.missingEntry(path)
        }
        return entry
    }

    private func checkedSize(
        _ size: UInt64,
        entryPath: String
    ) throws -> Int64 {
        guard size <= UInt64(Int64.max) else {
            throw ArchiveReadError.invalidEntrySize(entryPath)
        }
        return Int64(size)
    }
}

private struct PrefixComplete: Error {}

private struct ConsumerFailure: Error {
    let underlying: any Error
}

private final class PrefixAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var storedData = Data()

    init(capacity: Int) {
        self.capacity = capacity
    }

    var data: Data {
        lock.withLock { storedData }
    }

    func append(_ data: Data) -> Bool {
        lock.withLock {
            let remaining = capacity - storedData.count
            if remaining > 0 {
                storedData.append(data.prefix(remaining))
            }
            return storedData.count >= capacity
        }
    }
}
