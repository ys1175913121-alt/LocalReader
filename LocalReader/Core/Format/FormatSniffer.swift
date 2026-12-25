import Foundation

enum FormatSniffer {
    static func knownFormat(forExtension fileExtension: String) -> FileFormat? {
        switch fileExtension.lowercased() {
        case "zip": .zip
        case "cbz": .cbz
        case "rar": .rar
        case "cbr": .cbr
        case "7z": .sevenZip
        case "cb7": .cb7
        case "tar": .tar
        case "cbt": .cbt
        case "gz", "gzip", "tgz": .gzip
        case "bz2", "bzip2", "tbz2": .bzip2
        case "xz", "txz": .xz
        case "pdf": .pdf
        case "jpg", "jpeg": .jpeg
        case "png": .png
        case "gif": .gif
        case "webp": .webp
        case "tif", "tiff": .tiff
        case "bmp": .bmp
        case "heic", "heif": .heif
        case "avif": .avif
        case "epub": .epub
        case "txt": .text
        case "md", "markdown": .markdown
        case "htm", "html": .html
        case "doc": .doc
        case "docx": .docx
        default: nil
        }
    }

    static func detect(prefix: Data, fileExtension: String) -> FileFormat {
        let bytes = [UInt8](prefix.prefix(16))
        let ext = fileExtension.lowercased()

        if starts(bytes, [0x50, 0x4B, 0x03, 0x04]) || starts(bytes, [0x50, 0x4B, 0x05, 0x06]) {
            if ext == "epub" { return .epub }
            if ext == "docx" { return .docx }
            return ext == "cbz" ? .cbz : .zip
        }
        if starts(bytes, [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]), ext == "doc" {
            return .doc
        }
        if starts(bytes, [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07]) {
            return ext == "cbr" ? .cbr : .rar
        }
        if starts(bytes, [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) {
            return ext == "cb7" ? .cb7 : .sevenZip
        }
        if starts(bytes, Array("%PDF".utf8)) { return .pdf }
        if starts(bytes, [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts(bytes, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if starts(bytes, Array("GIF8".utf8)) { return .gif }
        return knownFormat(forExtension: ext) ?? .unknown
    }

    private static func starts(_ bytes: [UInt8], _ signature: [UInt8]) -> Bool {
        bytes.count >= signature.count && Array(bytes.prefix(signature.count)) == signature
    }
}
