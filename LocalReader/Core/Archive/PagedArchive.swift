import Foundation
import ImageIO

/// ZIP and RAR both supply one verified member at a time to the memory reader.
struct PagedArchive: Sendable {
    private let url: URL
    private let isRAR: Bool
    private let password: String
    private let entries: [ArchiveEntryDescriptor]
    let books: [SevenZipCatalogue.Book]

    init(source: SevenZipSource, password: String, verifyForImport: Bool) throws {
        url = source.first
        isRAR = source.isRAR
        self.password = password
        let members = try SecurityScope.system.withAccess(to: source.first) { url in
            if source.isRAR {
                let reader = LockedRAR(password: password)
                let entries = try reader.entries(in: url)
                if verifyForImport, let probe = entries.first(where: { $0.encrypted && $0.uncompressedSize > 0 }) {
                    try reader.verify(in: url, member: probe)
                }
                return entries
            }
            let reader = try ComicCursor(url: url, zip: true, password: password)
            var needsVerification = verifyForImport
            var result = [ArchiveEntryDescriptor]()
            var names = Set<String>()
            while let entry = try reader.next() {
                guard !(try ArchivePath(entry.path)).isMetadata,
                      let type = FormatSniffer.knownFormat(forExtension: (entry.path as NSString).pathExtension),
                      type.isImage || type == .pdf else { continue }
                guard names.insert(entry.path).inserted else { throw SevenZipFailure.invalid }
                if needsVerification, entry.encrypted, entry.uncompressedSize > 0 {
                    try reader.consume(entry) { _ in }
                    needsVerification = false
                }
                result.append(entry)
            }
            guard !result.isEmpty else { throw SevenZipFailure.empty }
            return result.sorted { NaturalPathSort().compare($0.path, $1.path) == .orderedAscending }
        }
        entries = members
        books = try source.grouped(members.map { member in
            guard let format = FormatSniffer.knownFormat(forExtension: (member.path as NSString).pathExtension)
            else { throw SevenZipFailure.invalid }
            return (member.path, UInt64(member.uncompressedSize), format)
        })
    }

    fileprivate func bytes(_ member: ArchiveEntryDescriptor, progress: ArchiveProgress? = nil) throws -> Data {
        guard UInt64(member.uncompressedSize) <= SevenZipSource.memoryLimit else { throw SevenZipFailure.memory }
        return try SecurityScope.system.withAccess(to: url) { file in
            if isRAR { return try LockedRAR(password: password, progress: progress).data(in: file, for: member) }
            let cursor = try ComicCursor(url: file, zip: true, password: password)
            while let entry = try cursor.next() {
                guard entry.path == member.path else { continue }
                guard entry == member else { throw SevenZipFailure.invalid }
                var data = Data()
                progress?.startExtraction()
                try cursor.consume(entry, progress: progress) { data.append($0) }
                return data
            }
            throw SevenZipFailure.invalid
        }
    }

    func open(_ book: SevenZipCatalogue.Book, isPrivate: Bool, progress: ArchiveProgress) async throws -> SevenZipBooks {
        guard books.contains(book), let index = book.entries.first else { throw SevenZipFailure.invalid }
        let root = URL(string: isRAR ? "reader-memory://rar/" : "reader-memory://zip/")!
        let first = entries[index]
        let verified = try bytes(first, progress: progress)
        let session: ReaderSession
        var loader: ArchivePages?
        if book.isPDF {
            let pdf = root.appendingPathComponent("book.pdf")
            session = try SevenZipBooks.session(path: first.path, url: pdf, memory: [pdf: verified], pages: nil)
        } else {
            var paths = [URL]()
            var members = [String: ArchiveEntryDescriptor]()
            var sizes = [URL: Int64]()
            for i in book.entries {
                try Task.checkCancellation()
                let entry = entries[i]
                let local = root.appendingPathComponent(String(i)).appendingPathExtension((entry.path as NSString).pathExtension)
                members[local.lastPathComponent] = entry
                sizes[local] = entry.uncompressedSize
                paths.append(local)
            }
            session = try SevenZipBooks.session(path: book.title, url: root, memory: [:], pages: paths, pageSizes: sizes)
            loader = ArchivePages(archive: self, members: members, first: first, verified: verified)
        }
        return SevenZipBooks(directory: nil, sessions: [session], skipped: [], images: [:], pageLoader: loader)
    }
}

private struct ArchivePages: ImagePageLoading {
    let archive: PagedArchive
    let members: [String: ArchiveEntryDescriptor]
    let first: ArchiveEntryDescriptor
    let verified: Data

    func loadPage(rootURL: URL, page: PageRecord, targetPixelSize: CGSize) async throws -> ReaderPageImage {
        try Task.checkCancellation()
        guard let entry = members[page.sourceLocator] else { throw SevenZipFailure.invalid }
        let bytes = try entry == first ? verified : archive.bytes(entry)
        guard let image = CGImageSourceCreateWithData(bytes as CFData, nil) else {
            throw DirectoryImageLoadingError.invalidImage
        }
        return try ImagePageDecoder.thumbnail(source: image, targetPixelSize: targetPixelSize)
    }
}
