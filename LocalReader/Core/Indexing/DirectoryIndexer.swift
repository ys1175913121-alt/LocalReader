import CryptoKit
import Foundation

enum DirectoryIndexError: LocalizedError, Equatable {
    case notDirectory
    case enumerationFailed
    case noImages

    var errorDescription: String? {
        switch self {
        case .notDirectory:
            L10n.text("选择的位置不是文件夹。")
        case .enumerationFailed:
            L10n.text("无法读取所选文件夹。")
        case .noImages:
            L10n.text("所选文件夹中没有可读取的图片。")
        }
    }
}

protocol DirectoryIndexing: Sendable {
    func index(rootURL: URL, shelfItemID: UUID, sourceID: UUID) throws -> PageManifest
}

struct DirectoryIndexer: DirectoryIndexing {
    var recursive = true

    private struct Candidate {
        let relativePath: String
        let format: FileFormat
        let byteCount: Int64
        let modifiedAt: Date?
    }

    func index(rootURL: URL, shelfItemID: UUID, sourceID: UUID) throws -> PageManifest {
        var documents: [String] = []
        return try index(rootURL: rootURL, shelfItemID: shelfItemID, sourceID: sourceID, documents: &documents)
    }

    func index(rootURL: URL, shelfItemID: UUID, sourceID: UUID, documents: inout [String],
               onSkipped: ((String) -> Void)? = nil) throws -> PageManifest {
        try Task.checkCancellation()
        let rootValues: URLResourceValues
        do {
            rootValues = try rootURL.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            )
        } catch {
            throw DirectoryIndexError.enumerationFailed
        }
        guard rootValues.isDirectory == true,
              rootValues.isSymbolicLink != true
        else {
            throw DirectoryIndexError.notDirectory
        }

        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isRegularFileKey,
            .isHiddenKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .fileSizeKey,
            .contentModificationDateKey
        ]
        var unreadable: [URL] = []
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: Array(keys),
            options: recursive ? [.skipsHiddenFiles, .skipsPackageDescendants]
                               : [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants],
            errorHandler: { url, _ in
                unreadable.append(url)
                return true
            }
        ) else {
            throw DirectoryIndexError.enumerationFailed
        }

        var candidates: [Candidate] = []
        var skippedCount = 0

        while let url = enumerator.nextObject() as? URL {
            try Task.checkCancellation()
            let values: URLResourceValues
            do {
                values = try url.resourceValues(forKeys: keys)
            } catch {
                unreadable.append(url)
                continue
            }

            if values.isSymbolicLink == true || (values.isPackage == true && values.isDirectory == true) {
                if values.isDirectory == true || values.isPackage == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            if values.isHidden == true {
                if values.isDirectory == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else { continue }
            guard let relativePath = relativePath(for: url, under: rootURL) else {
                throw DirectoryIndexError.enumerationFailed
            }
            if let type = FormatSniffer.knownFormat(forExtension: url.pathExtension),
               type == .pdf || type.isComicArchive || type.isBookText || type.isWordDocument {
                documents.append(relativePath)
                skippedCount += 1
                continue
            }
            guard let format = ImageTypeDetector.detect(url: url) else {
                skippedCount += 1
                continue
            }

            candidates.append(
                Candidate(
                    relativePath: relativePath,
                    format: format,
                    byteCount: Int64(values.fileSize ?? 0),
                    modifiedAt: values.contentModificationDate
                )
            )
        }

        // Only an explicit user import can accept a partial tree. A refresh
        // must never replace an existing manifest with an incomplete one.
        for url in unreadable {
            guard let onSkipped, let path = relativePath(for: url, under: rootURL) else {
                throw DirectoryIndexError.enumerationFailed
            }
            onSkipped(path)
            skippedCount += 1
        }
        try Task.checkCancellation()
        candidates.sort { lhs, rhs in
            let result = NaturalPathSort().compare(lhs.relativePath, rhs.relativePath)
            if result == .orderedSame {
                return lhs.relativePath.utf8.lexicographicallyPrecedes(rhs.relativePath.utf8)
            }
            return result == .orderedAscending
        }
        guard !candidates.isEmpty else { throw DirectoryIndexError.noImages }

        let pages = try candidates.enumerated().map { index, candidate in
            try Task.checkCancellation()
            let chapterPath = (candidate.relativePath as NSString).deletingLastPathComponent
            return PageRecord(
                id: pageID(sourceID: sourceID, candidate: candidate),
                shelfItemID: shelfItemID,
                sourceID: sourceID,
                pageIndex: index,
                relativePath: candidate.relativePath,
                chapterPath: chapterPath == "." ? nil : chapterPath,
                mediaType: candidate.format,
                byteCount: candidate.byteCount,
                pixelWidth: nil,
                pixelHeight: nil,
                sourceLocator: candidate.relativePath,
                modifiedAt: candidate.modifiedAt,
                checksum: nil
            )
        }

        return PageManifest(
            shelfItemID: shelfItemID,
            sourceID: sourceID,
            revision: 1,
            sourceFingerprint: sourceFingerprint(pages: pages),
            pages: pages,
            skippedCount: skippedCount,
            generatedAt: .now
        )
    }

    private func relativePath(for url: URL, under rootURL: URL) -> String? {
        let rootComponents = rootURL.standardizedFileURL.pathComponents
        let childComponents = url.standardizedFileURL.pathComponents
        guard childComponents.count > rootComponents.count,
              childComponents.starts(with: rootComponents)
        else {
            return nil
        }
        let relativeComponents = childComponents.dropFirst(rootComponents.count)
        guard !relativeComponents.contains("..") else { return nil }
        return relativeComponents.joined(separator: "/")
    }

    private func pageID(sourceID: UUID, candidate: Candidate) -> String {
        let timestamp = candidate.modifiedAt?.timeIntervalSince1970 ?? 0
        let input = [
            sourceID.uuidString,
            candidate.relativePath,
            String(candidate.byteCount),
            String(timestamp)
        ].joined(separator: "\u{0}")
        return digest(input)
    }

    func sourceFingerprint(pages: [PageRecord]) -> String {
        digest(pages.map(\.id).joined(separator: "\n"))
    }

    private func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
