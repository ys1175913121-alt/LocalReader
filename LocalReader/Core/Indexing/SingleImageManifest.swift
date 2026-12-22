import Foundation

enum SingleImageManifest {
    static func make(
        item: ShelfItem,
        source: ContentSource,
        generatedAt: Date = .now
    ) -> PageManifest {
        let revision = max(item.manifestRevision, 1)
        return PageManifest(
            shelfItemID: item.id,
            sourceID: source.id,
            revision: revision,
            sourceFingerprint: item.fileFingerprint,
            pages: [
                PageRecord(
                    id: "single:\(source.id.uuidString.lowercased())",
                    shelfItemID: item.id,
                    sourceID: source.id,
                    pageIndex: 0,
                    relativePath: item.originalFileName,
                    chapterPath: nil,
                    mediaType: item.format,
                    byteCount: 0,
                    pixelWidth: nil,
                    pixelHeight: nil,
                    sourceLocator: item.originalFileName,
                    modifiedAt: nil,
                    checksum: nil
                )
            ],
            skippedCount: 0,
            generatedAt: generatedAt
        )
    }
}
