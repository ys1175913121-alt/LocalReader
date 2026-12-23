import Foundation

struct RelocationService: Sendable {
    let repository: any ShelfRepository
    let bookmarkCoder: any BookmarkCoding
    let securityScope: SecurityScope

    init(
        repository: any ShelfRepository,
        bookmarkCoder: any BookmarkCoding,
        securityScope: SecurityScope = .system
    ) {
        self.repository = repository
        self.bookmarkCoder = bookmarkCoder
        self.securityScope = securityScope
    }

    func rebind(item: ShelfItem, to url: URL) async throws -> ShelfItem {
        let source = try securityScope.withAccess(to: url) { scopedURL in
            (
                bookmarkData: try bookmarkCoder.encode(url: scopedURL),
                fingerprint: try FileFingerprint.make(url: scopedURL)
            )
        }
        var rebound = item
        rebound.rebindSource(
            originalFileName: url.lastPathComponent,
            bookmarkData: source.bookmarkData,
            fingerprint: source.fingerprint
        )
        if let sourceID = rebound.activeSourceID,
           var contentSource = try await repository.source(id: sourceID) {
            contentSource.bookmarkData = source.bookmarkData
            contentSource.managedRelativePath = nil
        contentSource.displayLocation = url.lastPathComponent
            contentSource.availability = .available
            contentSource.updatedAt = .now
            try await repository.saveRelocation(item: rebound, source: contentSource)
        } else {
            try await repository.save(item: rebound)
        }
        return rebound
    }
}
