import Foundation

struct UnifiedImagePageLoader: ImagePageLoading, Sendable {
    let directoryLoader: DirectoryImagePageLoader
    let archiveLoader: ArchivePageImageLoader

    init(
        securityScope: SecurityScope = .system,
        archiveCache: ArchivePageCache? = ArchivePageCache.shared
    ) {
        directoryLoader = DirectoryImagePageLoader(securityScope: securityScope)
        archiveLoader = ArchivePageImageLoader(
            securityScope: securityScope,
            cache: archiveCache
        )
    }

    func loadPage(
        rootURL: URL,
        page: PageRecord,
        targetPixelSize: CGSize
    ) async throws -> ReaderPageImage {
        if FormatSniffer.knownFormat(forExtension: rootURL.pathExtension)?.isComicArchive == true {
            return try await archiveLoader.loadPage(
                rootURL: rootURL,
                page: page,
                targetPixelSize: targetPixelSize
            )
        } else {
            return try await directoryLoader.loadPage(
                rootURL: rootURL,
                page: page,
                targetPixelSize: targetPixelSize
            )
        }
    }
}
