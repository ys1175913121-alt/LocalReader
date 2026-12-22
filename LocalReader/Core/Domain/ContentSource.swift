import Foundation

enum SourceKind: String, Codable, Sendable {
    case localFile
    case imageDirectory
    case archive
    case remoteURL

    var displayName: String {
        switch self {
        case .localFile: L10n.text("文件")
        case .imageDirectory: L10n.text("图片文件夹")
        case .archive: L10n.text("压缩包")
        case .remoteURL: L10n.text("远程文件")
        }
    }
}

enum ReaderKind: String, Codable, Sendable {
    case imagePages
    case pdf
    case reflowableText
    case quickLook
}

enum IndexStatus: String, Codable, Sendable {
    case idle
    case indexing
    case ready
    case stale
    case failed
}

enum SourceAvailability: String, Codable, Sendable {
    case available
    case unavailable
    case expired
    case unsupported
}

enum ArchiveAccessMode: String, Codable, Sendable {
    case direct
    case extracted
}

extension FileFormat {
    var defaultSourceKind: SourceKind {
        switch self {
        case .zip, .cbz, .rar, .cbr, .sevenZip, .cb7, .tar, .cbt,
             .gzip, .bzip2, .xz:
            .archive
        default:
            .localFile
        }
    }

    var defaultReaderKind: ReaderKind {
        switch self {
        case .zip, .cbz, .rar, .cbr, .sevenZip, .cb7, .tar, .cbt,
             .gzip, .bzip2, .xz, .jpeg, .png, .gif, .webp, .tiff,
             .bmp, .heif, .avif:
            .imagePages
        case .text, .markdown, .epub:
            .reflowableText
        case .pdf:
            .pdf
        default:
            .quickLook
        }
    }
}

struct ContentSource: Identifiable, Equatable, Sendable {
    let id: UUID
    let shelfItemID: UUID
    var kind: SourceKind
    var bookmarkData: Data?
    var secretReference: String?
    var displayLocation: String
    var managedRelativePath: String?
    var relativeOutputPath: String?
    var archiveAccessMode: ArchiveAccessMode?
    var availability: SourceAvailability
    let createdAt: Date
    var updatedAt: Date
}

struct ImportedShelfContent: Equatable, Sendable {
    let item: ShelfItem
    let source: ContentSource
    let manifest: PageManifest?
}
