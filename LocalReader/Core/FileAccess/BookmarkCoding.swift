import Foundation

protocol BookmarkCoding: Sendable {
    func encode(url: URL) throws -> Data
    func resolve(data: Data) throws -> (url: URL, isStale: Bool)
}

struct SystemBookmarkCoder: BookmarkCoding {
    #if targetEnvironment(macCatalyst)
    private let creationOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    private let resolutionOptions: URL.BookmarkResolutionOptions = [.withoutUI, .withSecurityScope]
    #else
    private let creationOptions: URL.BookmarkCreationOptions = .minimalBookmark
    private let resolutionOptions: URL.BookmarkResolutionOptions = .withoutUI
    #endif

    func encode(url: URL) throws -> Data {
        try url.bookmarkData(
            options: creationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    func resolve(data: Data) throws -> (url: URL, isStale: Bool) {
        if let sample = SampleBook.matching(data) { return (try sample.url, false) }
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: resolutionOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return (url, isStale)
    }
}
