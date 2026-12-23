import Foundation

enum ArchiveEntryKind: Equatable, Sendable {
    case file
    case directory
    case symbolicLink
}

struct ArchiveEntryDescriptor: Equatable, Sendable {
    let path: String
    let compressedSize: Int64
    let uncompressedSize: Int64
    let checksum: UInt32
    let kind: ArchiveEntryKind
    // A solid archive must not be re-opened once per entry when building its index.
    var indexByName = false
    var encrypted = false
}

protocol ArchiveReading: Sendable {
    func entries(in archiveURL: URL) throws -> [ArchiveEntryDescriptor]

    func prefix(
        of entryPath: String,
        in archiveURL: URL,
        byteCount: Int
    ) throws -> Data

    func stream(
        entryPath: String,
        from archiveURL: URL,
        consumer: @Sendable (Data) throws -> Void
    ) throws
}
