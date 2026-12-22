import Foundation

// Each book owns just the images directly inside one directory. Pages keep the
// original locator, relative to the single security-scoped URL the user granted.
enum DirectoryBooks {
    static func split(item: ShelfItem, source: ContentSource, manifest: PageManifest) throws -> [DirectoryImportResult] {
        let archive = source.kind == .archive
        let pages = manifest.pages
        guard !pages.isEmpty else { throw DirectoryIndexError.noImages }
        guard pages.contains(where: { $0.relativePath.contains("/") }) else {
            return [DirectoryImportResult(item: item, source: source, manifest: manifest)]
        }
        let groups = try Dictionary(grouping: pages) { page -> String in
            try Task.checkCancellation()
            return (page.relativePath as NSString).deletingLastPathComponent
        }
        // Preserve the existing ID, custom title, cover and history on the book
        // containing the current page. Books without history start at page one.
        let oldIndex = min(item.readingProgress?.pageIndex ?? 0, pages.count - 1)
        let keep = (pages[oldIndex].relativePath as NSString).deletingLastPathComponent
        let paths = groups.keys.sorted {
            let order = NaturalPathSort().compare($0, $1)
            return order == .orderedSame ? $0.utf8.lexicographicallyPrecedes($1.utf8) : order == .orderedAscending
        }
        return try paths.map { path in
            try Task.checkCancellation()
            let retained = path == keep
            let id = retained ? item.id : UUID()
            let sourceID = retained ? source.id : UUID()
            let revision = retained ? manifest.revision : 1
            let name = path.isEmpty ? item.originalFileName : (path as NSString).lastPathComponent
            let suffix = path.isEmpty ? (archive ? "/卷首" : "") : "/" + path
            let group = groups[path]!
            let records = try group.enumerated().map { index, page in
                try Task.checkCancellation()
                return PageRecord(id: page.id, shelfItemID: id, sourceID: sourceID, pageIndex: index,
                                  relativePath: (page.relativePath as NSString).lastPathComponent,
                                  chapterPath: nil, mediaType: page.mediaType, byteCount: page.byteCount,
                                  pixelWidth: page.pixelWidth, pixelHeight: page.pixelHeight,
                                  sourceLocator: page.sourceLocator.isEmpty ? page.relativePath : page.sourceLocator,
                                  modifiedAt: page.modifiedAt, checksum: page.checksum)
            }
            let fingerprint = archive ? item.fileFingerprint : DirectoryIndexer().sourceFingerprint(pages: records)
            var book = ShelfItem(id: id, bookmarkData: item.bookmarkData,
                                 originalFileName: archive ? item.originalFileName : name,
                                 displayName: retained && item.displayName != item.originalTitle ? item.displayName : name,
                                 fileFingerprint: fingerprint, format: archive ? item.format : .unknown, sourceKind: source.kind,
                                 readerKind: .imagePages, activeSourceID: sourceID, manifestRevision: revision,
                                 indexStatus: .ready, folderID: item.folderID, status: item.status,
                                 lastOpenedAt: retained ? item.lastOpenedAt : nil, createdAt: item.createdAt)
            if retained, item.readingProgress != nil, let offset = group.firstIndex(where: { $0.pageIndex == oldIndex }) {
                book.readingProgress = ReadingProgress(pageIndex: offset, pageCount: records.count)
            }
            let location = (archive ? source.displayLocation : item.originalFileName) + suffix
            book.directoryPath = location
            let child = ContentSource(id: sourceID, shelfItemID: id, kind: source.kind,
                                      bookmarkData: source.bookmarkData, secretReference: nil,
                                      displayLocation: location,
                                      managedRelativePath: source.managedRelativePath.map { $0 + suffix },
                                      relativeOutputPath: nil, archiveAccessMode: source.archiveAccessMode, availability: source.availability,
                                      createdAt: source.createdAt, updatedAt: .now)
            let index = PageManifest(shelfItemID: id, sourceID: sourceID, revision: revision,
                                     sourceFingerprint: fingerprint, pages: records,
                                     skippedCount: retained ? manifest.skippedCount : 0, generatedAt: manifest.generatedAt)
            return DirectoryImportResult(item: book, source: child, manifest: index)
        }
    }
}
