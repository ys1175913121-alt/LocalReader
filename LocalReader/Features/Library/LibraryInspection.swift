import CryptoKit
import Foundation

struct LibraryReport: Sendable {
    struct Group: Identifiable, Sendable {
        let id: String
        let books: [ShelfItem]
    }

    var duplicates: [Group] = []
    var sameNames: [Group] = []
    var missing: [ShelfItem] = []
    var uncertain: [ShelfItem] = []
    var locations: [UUID: String] = [:]
    var changes: [SourceCheck] = []
    var isEmpty: Bool { duplicates.isEmpty && sameNames.isEmpty && missing.isEmpty && uncertain.isEmpty }
    var suggestions: Set<UUID> {
        Set(duplicates.flatMap { $0.books.dropFirst().map(\.id) })
    }

    // A record can be both the representative of a content group and part of
    // a same-name group. Protect a survivor across both before selecting extras.
    func selectAll(from current: Set<UUID>, namesOnly: Bool = false) -> Set<UUID> {
        let groups = namesOnly ? sameNames : duplicates + sameNames
        var chosen = current
        var protected = Set<UUID>()
        if namesOnly {
            for group in duplicates {
                let keepers = group.books.filter { !current.contains($0.id) }
                if keepers.count == 1, let last = keepers.first { protected.insert(last.id) }
            }
        }
        for group in groups {
            if group.books.contains(where: { protected.contains($0.id) }) { continue }
            if let keeper = group.books.first(where: { !current.contains($0.id) }) ?? group.books.first {
                protected.insert(keeper.id)
            }
        }
        for group in groups {
            chosen.formUnion(group.books.map(\.id))
        }
        chosen.subtract(protected)
        return chosen
    }

    func keepsOnePerGroup(_ selection: Set<UUID>) -> Bool {
        (duplicates + sameNames).allSatisfy { group in
            group.books.contains { !selection.contains($0.id) }
        }
    }

    // Recheck before removing any record. A restored file, altered copy or
    // vanished keeper invalidates its selection.
    func eligible(_ selection: Set<UUID>, after fresh: LibraryReport) -> Set<UUID> {
        guard keepsOnePerGroup(selection), fresh.keepsOnePerGroup(selection) else { return [] }
        var allowed = Set(missing.map(\.id)).intersection(fresh.missing.map(\.id))
        for (before, after) in [(duplicates, fresh.duplicates), (sameNames, fresh.sameNames)] {
            let current = Dictionary(uniqueKeysWithValues: after.map { ($0.id, Set($0.books.map(\.id))) })
            for group in before {
                let ids = Set(group.books.map(\.id))
                if current[group.id] == ids && !ids.isSubset(of: selection) {
                    allowed.formUnion(ids)
                } else if !ids.isDisjoint(with: selection) {
                    return []
                }
            }
        }
        return allowed.intersection(selection)
    }
}

struct SourceCheck: Sendable {
    let item: ShelfItem
    let missing: Bool
    var bookmark: Data?
    var newName: String?
}

struct LibraryInspection: Sendable {
    let repository: any ShelfRepository
    var managedRoot: URL?
    var coder: any BookmarkCoding = SystemBookmarkCoder()

    private struct Candidate {
        let item: ShelfItem
        let url: URL
        let size: Int
        let modified: Date?
    }

    // Volumes, file providers and iCloud placeholders can be temporarily offline.
    // Never interpret an arbitrary permission or resolution error as deletion.
    static func isMissing(_ error: Error, url: URL?) -> Bool {
        if let url, url.path.hasPrefix("/Volumes/") || url.path.contains("/Library/CloudStorage/")
            || url.path.contains("/FileProvider/") || url.path.contains("/Mobile Documents/") || url.path.contains("/File Provider Storage/") {
            return false
        }
        let ns = error as NSError
        return (ns.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(ns.code))
            || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOENT))
    }

    static func nameKey(_ item: ShelfItem) -> String {
        // Different chapters of a split archive share a single physical filename.
        let name = splitPath(item) ?? item.originalFileName
        return name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func splitPath(_ item: ShelfItem) -> String? {
        guard item.sourceKind == .archive, let path = item.directoryPath,
              path.hasPrefix(item.originalFileName + "/") else { return nil }
        return path
    }

    private static func groups(_ table: [String: [ShelfItem]]) -> [LibraryReport.Group] {
        table.filter { $0.value.count > 1 }.map { key, books in
            // Keep the most recently read entry, then prefer customized metadata.
            let sorted = books.sorted { a, b in
                if (a.readingProgress == nil) != (b.readingProgress == nil) { return a.readingProgress != nil }
                if a.lastOpenedAt != b.lastOpenedAt { return (a.lastOpenedAt ?? .distantPast) > (b.lastOpenedAt ?? .distantPast) }
                func rank(_ item: ShelfItem) -> Int {
                    (item.readingProgress == nil ? 0 : 4) + (item.displayName == item.originalTitle ? 0 : 2)
                        + (item.coverRevision == nil ? 0 : 1) + (item.folderID == nil ? 0 : 1)
                }
                if rank(a) != rank(b) { return rank(a) > rank(b) }
                return a.createdAt == b.createdAt ? a.id.uuidString < b.id.uuidString : a.createdAt < b.createdAt
            }
            return LibraryReport.Group(id: key, books: sorted)
        }.sorted { $0.id < $1.id }
    }

    func scan(items: [ShelfItem], managedPaths: [UUID: String], full: Bool) async throws -> LibraryReport {
        var report = LibraryReport()
        var candidates = [Int: [Candidate]]()
        var identical = [String: [ShelfItem]]()
        var names = [String: [ShelfItem]]()
        for original in items where original.sample == nil && original.sourceKind != .remoteURL {
            try Task.checkCancellation()
            var item = original
            var resolvedURL: URL?
            let managed = managedPaths[item.id]
            report.locations[item.id] = managed ?? item.directoryPath ?? item.originalFileName
            if !full, managed != nil && item.status == .available { continue }
            do {
                if let link = item.archiveLink {
                    let source = try link.resolve(coder: coder)
                    resolvedURL = source.first
                    let access = source.grants.filter { $0.startAccessingSecurityScopedResource() }
                    defer { access.forEach { $0.stopAccessingSecurityScopedResource() } }
                    _ = try source.first.checkResourceIsReachable()
                    if item.status == .unavailable { report.changes.append(SourceCheck(item: item, missing: false)) }
                    // Several records can point to distinct books in one archive.
                    continue
                }
                let resolved: (url: URL, isStale: Bool)
                if let managed, let managedRoot {
                    let path = try ManagedRelativePath(managed)
                    let root = managedRoot.resolvingSymlinksInPath()
                    _ = try root.checkResourceIsReachable()
                    let target = root.appendingPathComponent(path.value).resolvingSymlinksInPath()
                    guard target.path.hasPrefix(root.path + "/") else { throw CocoaError(.fileReadNoPermission) }
                    resolved = (target, false)
                } else {
                    resolved = try coder.resolve(data: item.bookmarkData)
                }
                let root = resolved.url
                resolvedURL = root
                guard root.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
                var target = root
                if item.sourceKind == .imageDirectory, let sourceID = item.activeSourceID,
                   let first = try await repository.firstPage(shelfItemID: item.id, sourceID: sourceID) {
                    let parent = (first.sourceLocator as NSString).deletingLastPathComponent
                    if !parent.isEmpty {
                        let relative = try ManagedRelativePath(parent)
                        target = root.appendingPathComponent(relative.value, isDirectory: true)
                    }
                }
                resolvedURL = target
                try SecurityScope.system.withAccess(to: root) { url in
                    _ = try target.checkResourceIsReachable()
                    let values = try target.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey,
                        .fileSizeKey, .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
                    if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded {
                        throw CocoaError(.fileReadUnknown)
                    }
                    let directory = item.sourceKind == .imageDirectory
                    guard (directory ? values.isDirectory : values.isRegularFile) == true,
                          FileManager.default.isReadableFile(atPath: target.path),
                          !(managed != nil && item.status == .unavailable) else { throw CocoaError(.fileReadUnknown) }
                    let split = Self.splitPath(item)
                    let renamed = target.lastPathComponent != item.originalFileName && split == nil && managed == nil
                    if managed == nil && (resolved.isStale || renamed || item.status == .unavailable) {
                        let data = try coder.encode(url: url)
                        report.changes.append(SourceCheck(item: original, missing: false, bookmark: data,
                                                          newName: renamed ? target.lastPathComponent : nil))
                        if renamed {
                            let custom = item.displayName != item.originalTitle
                            item.rebindSource(originalFileName: target.lastPathComponent,
                                              bookmarkData: data, fingerprint: item.fileFingerprint)
                            if !custom { item.displayName = item.originalTitle }
                        }
                    }
                    if let split {
                        report.locations[item.id] = target.deletingLastPathComponent().appendingPathComponent(split).path
                    } else {
                        report.locations[item.id] = managed ?? target.path
                    }
                    guard full else { return }
                    names[Self.nameKey(item), default: []].append(item)
                    if directory || split != nil {
                        // Compare only the exact same directory or sub-book, never a shared parent grant.
                        let key = "path:" + target.standardizedFileURL.path + "\u{0}" + (split ?? "")
                        identical[key, default: []].append(item)
                    } else if let size = values.fileSize, size > 0 {
                        candidates[size, default: []].append(Candidate(item: item, url: url, size: size,
                                                                       modified: values.contentModificationDate))
                    }
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                // A deleted file can cause bookmark resolution itself to throw
                // NSFileNoSuchFileError without a URL. Use its last location only
                // for classification. Never reopen a path without its grant.
                var failedURL = resolvedURL ?? ((error as NSError).userInfo[NSURLErrorKey] as? URL)
                if failedURL == nil, managed == nil, Self.isMissing(error, url: nil),
                   let path = NSURL.resourceValues(forKeys: [.pathKey], fromBookmarkData: item.bookmarkData)?[.pathKey] as? String,
                   path.hasPrefix("/") {
                    failedURL = URL(fileURLWithPath: path, isDirectory: item.sourceKind == .imageDirectory)
                }
                if let failedURL, Self.isMissing(error, url: failedURL) {
                    report.missing.append(item)
                    if managed == nil && item.status == .available {
                        report.changes.append(SourceCheck(item: item, missing: true))
                    }
                } else {
                    report.uncertain.append(item)
                }
            }
        }
        guard full else { return report }
        for batch in candidates.values where batch.count > 1 {
            for candidate in batch {
                try Task.checkCancellation()
                do {
                    let digest = try Self.digest(candidate)
                    identical[digest, default: []].append(candidate.item)
                } catch is CancellationError { throw CancellationError() }
                catch { report.uncertain.append(candidate.item) }
            }
        }
        report.duplicates = Self.groups(identical)
        let extra = Set(report.duplicates.flatMap { $0.books.dropFirst().map(\.id) })
        let uncertain = Set(report.uncertain.map(\.id))
        report.sameNames = Self.groups(names.mapValues { $0.filter { !extra.contains($0.id) && !uncertain.contains($0.id) } })
        return report
    }

    private static func digest(_ candidate: Candidate) throws -> String {
        try SecurityScope.system.withAccess(to: candidate.url) { url in
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hash = SHA256()
            var total = 0
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                try Task.checkCancellation()
                total += chunk.count
                hash.update(data: chunk)
            }
            let end = try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey])
            guard total == candidate.size, end.contentModificationDate == candidate.modified else {
                throw CocoaError(.fileReadUnknown)
            }
            return "file:" + hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }
}
