import Foundation

enum ReaderPreparationError: LocalizedError, Equatable {
    case itemNotFound
    case itemUnavailable
    case activeSourceMissing
    case sourceNotFound
    case sourceOwnershipMismatch
    case sourceUnavailable
    case unsupportedSource
    case unsupportedReader
    case bookmarkMissing
    case bookmarkStale
    case bookmarkInvalid
    case manifestNotFound
    case emptyManifest
    case manifestOwnershipMismatch
    case invalidManifest

    var errorDescription: String? {
        switch self {
        case .itemNotFound:
            L10n.text("书架中找不到这个项目。")
        case .itemUnavailable:
            L10n.text("这个项目当前不可用，请重新选择源文件夹。")
        case .activeSourceMissing:
            L10n.text("这个项目没有可读取的活动来源。")
        case .sourceNotFound:
            L10n.text("找不到这个项目的来源记录。")
        case .sourceOwnershipMismatch:
            L10n.text("来源记录与书架项目不匹配。")
        case .sourceUnavailable:
            L10n.text("这个文件当前不可用，请重新选择来源。")
        case .unsupportedSource:
            L10n.text("当前来源暂不支持阅读。")
        case .unsupportedReader:
            L10n.text("这个项目暂不支持当前阅读方式。")
        case .bookmarkMissing:
            L10n.text("来源缺少本地访问凭据，请重新选择来源。")
        case .bookmarkStale:
            L10n.text("来源的本地访问凭据已失效，请重新选择来源。")
        case .bookmarkInvalid:
            L10n.text("无法恢复来源的位置，请重新选择来源。")
        case .manifestNotFound:
            L10n.text("找不到这个图片文件夹的页面索引。")
        case .emptyManifest:
            L10n.text("页面索引中没有可读取的图片。")
        case .manifestOwnershipMismatch:
            L10n.text("页面索引与当前图片文件夹不匹配。")
        case .invalidManifest:
            L10n.text("页面索引已损坏，请重新导入图片文件夹。")
        }
    }
}

struct ReaderPreparationService: Sendable {
    let repository: any ShelfRepository
    let bookmarkCoder: any BookmarkCoding

    func prepare(
        itemID: UUID,
        initialPageIndex: Int? = nil
    ) async throws -> ReaderSession {
        guard let item = try await repository.item(id: itemID) else {
            throw ReaderPreparationError.itemNotFound
        }
        guard item.status == .available else {
            throw ReaderPreparationError.itemUnavailable
        }
        guard let sourceID = item.activeSourceID else {
            throw ReaderPreparationError.activeSourceMissing
        }
        guard let source = try await repository.source(id: sourceID) else {
            throw ReaderPreparationError.sourceNotFound
        }
        guard source.id == sourceID, source.shelfItemID == item.id else {
            throw ReaderPreparationError.sourceOwnershipMismatch
        }
        guard source.availability == .available else {
            throw ReaderPreparationError.sourceUnavailable
        }
        let isPDF = item.readerKind == .pdf
            && item.format == .pdf
            && source.kind == .localFile
        let isImage = item.readerKind == .imagePages
            || (source.kind == .imageDirectory && item.readerKind == .quickLook)
        let isText = item.format.isBookText && source.kind == .localFile
        let isQuickLook = item.readerKind == .quickLook
            && item.format.isWordDocument
            && source.kind == .localFile
        guard isPDF || isImage || isText || isQuickLook else {
            throw ReaderPreparationError.unsupportedReader
        }
        guard let bookmarkData = source.bookmarkData, !bookmarkData.isEmpty else {
            throw ReaderPreparationError.bookmarkMissing
        }

        let resolved: (url: URL, isStale: Bool)
        do {
            resolved = try bookmarkCoder.resolve(data: bookmarkData)
        } catch {
            throw ReaderPreparationError.bookmarkInvalid
        }
        guard !resolved.isStale else {
            throw ReaderPreparationError.bookmarkStale
        }

        let requestedPage = initialPageIndex ?? item.readingProgress?.pageIndex ?? 0
        if isText {
            let text = try SecurityScope.system.withAccess(to: resolved.url) {
                try BookText.load($0, format: item.format)
            }
            return ReaderSession(item: item, source: source, content: .book(text),
                                 sourceURL: resolved.url, initialPageIndex: max(requestedPage, 0))
        }
        if isPDF || isQuickLook {
            let exists = SecurityScope.system.withAccess(to: resolved.url) {
                FileManager.default.fileExists(atPath: $0.path)
            }
            guard exists else {
                throw ReaderPreparationError.sourceUnavailable
            }
            return ReaderSession(
                item: item,
                source: source,
                content: isQuickLook ? .quickLook : .pdf,
                sourceURL: resolved.url,
                initialPageIndex: isQuickLook ? 0 : max(requestedPage, 0)
            )
        }

        let manifest: PageManifest
        switch (item.sourceKind, source.kind) {
        case (_, .imageDirectory):
            guard let stored = try await repository.manifest(shelfItemID: item.id) else {
                throw ReaderPreparationError.manifestNotFound
            }
            manifest = stored
        case (.archive, .archive) where item.format.isComicArchive:
            if let stored = try await repository.manifest(shelfItemID: item.id) {
                manifest = stored
            } else {
                // Earlier versions could save RAR/7Z/TAR bookmarks without a page index.
                manifest = try SecurityScope.system.withAccess(to: resolved.url) {
                    try ArchiveIndexer().index(archiveURL: $0, shelfItemID: item.id,
                                               sourceID: source.id, revision: 1)
                }
                var indexed = item
                indexed.manifestRevision = manifest.revision
                indexed.indexStatus = .ready
                try await repository.save(importedContent: ImportedShelfContent(
                    item: indexed, source: source, manifest: manifest))
            }
        case (.localFile, .localFile) where item.format.isImage:
            manifest = try await repository.manifest(shelfItemID: item.id)
                ?? SingleImageManifest.make(item: item, source: source)
        default:
            throw ReaderPreparationError.unsupportedSource
        }
        guard manifest.shelfItemID == item.id,
              manifest.sourceID == source.id,
              manifest.pages.allSatisfy({
                  $0.shelfItemID == item.id && $0.sourceID == source.id
              })
        else {
            throw ReaderPreparationError.manifestOwnershipMismatch
        }
        guard !manifest.pages.isEmpty else {
            throw ReaderPreparationError.emptyManifest
        }
        guard manifest.pages.enumerated().allSatisfy({ offset, page in
            page.pageIndex == offset
        }) else {
            throw ReaderPreparationError.invalidManifest
        }

        let pageIndex = min(max(requestedPage, 0), manifest.pages.count - 1)
        return ReaderSession(
            item: item,
            source: source,
            content: .image(manifest),
            sourceURL: resolved.url,
            initialPageIndex: pageIndex
        )
    }
}
