import CryptoKit
import Foundation

struct ArchiveLimits: Sendable, Equatable {
    let maximumEntryCount: Int
    let maximumExpandedBytes: Int64
    let maximumExpansionRatio: Double
    let maximumPageBytes: Int64

    static let standard = ArchiveLimits(
        maximumEntryCount: 100_000,
        maximumExpandedBytes: 50 * 1024 * 1024 * 1024,
        maximumExpansionRatio: 1_000,
        maximumPageBytes: 512 * 1024 * 1024
    )
}

enum ArchiveIndexError: LocalizedError, Equatable, Sendable {
    case noImages
    case unsafePath
    case symbolicLink
    case tooManyEntries
    case expandedSizeLimit
    case expansionRatioLimit
    case pageSizeLimit

    var errorDescription: String? {
        switch self {
        case .noImages:
            L10n.text("压缩包中没有可读取的图片。")
        case .unsafePath:
            L10n.text("压缩包包含不安全路径，已停止读取。")
        case .symbolicLink:
            L10n.text("压缩包包含符号链接，已停止读取。")
        case .tooManyEntries:
            L10n.text("压缩包项目数量超过安全上限。")
        case .expandedSizeLimit:
            L10n.text("压缩包预计展开大小超过安全上限。")
        case .expansionRatioLimit:
            L10n.text("压缩包展开比例异常，已停止读取。")
        case .pageSizeLimit:
            L10n.text("压缩包中有单页文件超过安全上限。")
        }
    }
}

protocol ArchiveIndexing: Sendable {
    func index(
        archiveURL: URL,
        shelfItemID: UUID,
        sourceID: UUID,
        revision: Int,
        generatedAt: Date
    ) throws -> PageManifest
}

struct ArchiveIndexer: ArchiveIndexing {
    let reader: any ArchiveReading
    let limits: ArchiveLimits

    init(
        reader: any ArchiveReading = ComicArchiveReader(),
        limits: ArchiveLimits = .standard
    ) {
        self.reader = reader
        self.limits = limits
    }

    func index(
        archiveURL: URL,
        shelfItemID: UUID,
        sourceID: UUID,
        revision: Int,
        generatedAt: Date = .now
    ) throws -> PageManifest {
        try Task.checkCancellation()
        let entries = try reader.entries(in: archiveURL)
        guard entries.count <= limits.maximumEntryCount else {
            throw ArchiveIndexError.tooManyEntries
        }

        var totalExpandedBytes: Int64 = 0
        var skippedCount = 0
        var seen = Set<String>()
        var candidates: [ArchivePageCandidate] = []
        candidates.reserveCapacity(entries.count)

        for entry in entries {
            try Task.checkCancellation()
            switch entry.kind {
            case .directory:
                continue
            case .symbolicLink:
                throw ArchiveIndexError.symbolicLink
            case .file:
                break
            }

            guard entry.uncompressedSize >= 0,
                  entry.compressedSize >= 0
            else {
                throw ArchiveIndexError.expandedSizeLimit
            }
            guard entry.uncompressedSize <= limits.maximumPageBytes else {
                throw ArchiveIndexError.pageSizeLimit
            }
            guard totalExpandedBytes <= limits.maximumExpandedBytes - entry.uncompressedSize else {
                throw ArchiveIndexError.expandedSizeLimit
            }
            totalExpandedBytes += entry.uncompressedSize

            let compressedSize = max(entry.compressedSize, 1)
            let expansionRatio = Double(entry.uncompressedSize) / Double(compressedSize)
            guard expansionRatio <= limits.maximumExpansionRatio else {
                throw ArchiveIndexError.expansionRatioLimit
            }

            let path: ArchivePath
            do {
                path = try ArchivePath(entry.path)
            } catch {
                throw ArchiveIndexError.unsafePath
            }
            guard !path.isMetadata else {
                skippedCount += 1
                continue
            }

            let ext = (path.value as NSString).pathExtension
            let known = FormatSniffer.knownFormat(forExtension: ext)
            let format: FileFormat
            if entry.indexByName || known?.isImage == true {
                format = known ?? .unknown
            } else {
                do {
                    let prefix = try reader.prefix(of: path.value, in: archiveURL, byteCount: 16)
                    format = FormatSniffer.detect(prefix: prefix, fileExtension: ext)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    skippedCount += 1
                    continue
                }
            }
            guard format.isImage, seen.insert(path.value).inserted else {
                skippedCount += 1
                continue
            }
            candidates.append(
                ArchivePageCandidate(
                    path: path.value,
                    format: format,
                    compressedSize: entry.compressedSize,
                    uncompressedSize: entry.uncompressedSize,
                    checksum: entry.checksum
                )
            )
        }

        let sortedCandidates = candidates.sorted { lhs, rhs in
            let order = NaturalPathSort().compare(lhs.path, rhs.path)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return lhs.path.utf8.lexicographicallyPrecedes(rhs.path.utf8)
        }
        guard !sortedCandidates.isEmpty else {
            throw ArchiveIndexError.noImages
        }

        let pages = sortedCandidates.enumerated().map { index, candidate in
            let pageID = Self.pageID(
                sourceID: sourceID,
                candidate: candidate
            )
            return PageRecord(
                id: pageID,
                shelfItemID: shelfItemID,
                sourceID: sourceID,
                pageIndex: index,
                relativePath: candidate.path,
                chapterPath: Self.chapterPath(for: candidate.path),
                mediaType: candidate.format,
                byteCount: candidate.uncompressedSize,
                pixelWidth: nil,
                pixelHeight: nil,
                sourceLocator: candidate.path,
                modifiedAt: nil,
                checksum: String(candidate.checksum)
            )
        }
        let sourceFingerprint = Self.sha256(
            pages.map(\.id).joined(separator: "\n")
        )
        return PageManifest(
            shelfItemID: shelfItemID,
            sourceID: sourceID,
            revision: max(revision, 1),
            sourceFingerprint: sourceFingerprint,
            pages: pages,
            skippedCount: skippedCount,
            generatedAt: generatedAt
        )
    }
}

private struct ArchivePageCandidate: Sendable {
    let path: String
    let format: FileFormat
    let compressedSize: Int64
    let uncompressedSize: Int64
    let checksum: UInt32
}

private extension ArchiveIndexer {
    static func pageID(sourceID: UUID, candidate: ArchivePageCandidate) -> String {
        sha256([
            sourceID.uuidString.lowercased(),
            candidate.path,
            String(candidate.compressedSize),
            String(candidate.uncompressedSize),
            String(candidate.checksum)
        ].joined(separator: "|"))
    }

    static func chapterPath(for path: String) -> String? {
        let components = path.split(separator: "/")
        guard components.count > 1 else { return nil }
        return components.dropLast().joined(separator: "/")
    }

    static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
