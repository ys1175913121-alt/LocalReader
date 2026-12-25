import Foundation

enum FileFormat: String, Codable, Sendable {
    case zip, cbz, rar, cbr, sevenZip, cb7, tar, cbt
    case gzip, bzip2, xz, pdf, jpeg, png, gif, webp, tiff, bmp, heif, avif
    case text, markdown, epub, html, doc, docx, unknown

    var isBookText: Bool { self == .text || self == .markdown || self == .epub }
    var isWordDocument: Bool { self == .doc || self == .docx }
    var isComicArchive: Bool { defaultSourceKind == .archive }

    var isImage: Bool {
        switch self {
        case .jpeg, .png, .gif, .webp, .tiff, .bmp, .heif, .avif:
            true
        default:
            false
        }
    }
}
