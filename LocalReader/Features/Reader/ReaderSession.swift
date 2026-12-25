import Foundation

enum ReaderSessionContent: Equatable, Sendable {
    case image(PageManifest)
    case pdf
    case book(BookText)
    case quickLook

    var book: BookText? {
        guard case .book(let book) = self else { return nil }
        return book
    }

    var imageManifest: PageManifest? {
        guard case .image(let manifest) = self else { return nil }
        return manifest
    }

    var isPDF: Bool {
        if case .pdf = self { return true }
        return false
    }

    var isQuickLook: Bool {
        if case .quickLook = self { return true }
        return false
    }
}

struct ReaderSession: Identifiable, Equatable, Sendable {
    var id: UUID { item.id }

    let item: ShelfItem
    let source: ContentSource
    let content: ReaderSessionContent
    let sourceURL: URL
    let initialPageIndex: Int
    var isTemporary = false
    var embeddedPDF: Data? = nil

    var manifest: PageManifest {
        guard let manifest = content.imageManifest else {
            preconditionFailure("PDF sessions do not have image manifests")
        }
        return manifest
    }
}

extension PageManifest {
    var chapters: [ReaderChapter] {
        var previous: String?
        var result = [ReaderChapter]()
        for page in pages {
            let path = page.chapterPath ?? ""
            if previous != path {
                result.append(ReaderChapter(title: page.chapterPath ?? L10n.text("卷首"), page: page.pageIndex))
                previous = path
            }
        }
        return result
    }
}
