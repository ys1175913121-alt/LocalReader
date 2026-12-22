import Foundation

struct PageManifest: Equatable, Sendable {
    let shelfItemID: UUID
    let sourceID: UUID
    var revision: Int
    var sourceFingerprint: String
    var pages: [PageRecord]
    var skippedCount: Int
    let generatedAt: Date
}

struct PageRecord: Identifiable, Equatable, Sendable {
    let id: String
    let shelfItemID: UUID
    let sourceID: UUID
    var pageIndex: Int
    let relativePath: String
    let chapterPath: String?
    let mediaType: FileFormat
    let byteCount: Int64
    var pixelWidth: Int?
    var pixelHeight: Int?
    let sourceLocator: String
    let modifiedAt: Date?
    let checksum: String?
}
