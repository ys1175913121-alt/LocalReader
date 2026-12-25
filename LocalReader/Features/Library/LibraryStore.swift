import Foundation
import Observation

enum ShelfSort: String, CaseIterable, Identifiable {
    var displayTitle: String { L10n.text(rawValue) }

    case source = "目录顺序"
    case newest = "最近导入"
    case oldest = "最早导入"
    case recent = "最近阅读"
    case title = "书名"
    case progress = "阅读进度"
    var id: String { rawValue }

    func ordered(_ items: [ShelfItem]) -> [ShelfItem] {
        items.sorted { a, b in
            // Bundled examples must not displace the user's own imports on upgrade.
            if self == .newest || (self == .recent && a.readingProgress == nil && b.readingProgress == nil) {
                let aSample = a.sample != nil
                if aSample != (b.sample != nil) { return !aSample }
            }
            switch self {
            case .source:
                let order = NaturalPathSort().compare(a.directoryPath ?? a.originalFileName, b.directoryPath ?? b.originalFileName)
                if order != .orderedSame { return order == .orderedAscending }
            case .title:
                let order = a.displayName.localizedStandardCompare(b.displayName)
                if order != .orderedSame { return order == .orderedAscending }
            case .recent:
                if (a.readingProgress == nil) != (b.readingProgress == nil) {
                    return a.readingProgress != nil
                }
                if a.readingProgress != nil {
                    let left = a.lastOpenedAt ?? .distantPast
                    let right = b.lastOpenedAt ?? .distantPast
                    if left != right { return left > right }
                }
            case .progress:
                let left = a.readingProgress?.fraction ?? 0
                let right = b.readingProgress?.fraction ?? 0
                if left != right { return left > right }
            case .newest, .oldest: break
            }
            if a.createdAt == b.createdAt {
                let order = NaturalPathSort().compare(a.directoryPath ?? a.originalFileName, b.directoryPath ?? b.originalFileName)
                if order != .orderedSame { return order == .orderedAscending }
                let title = NaturalPathSort().compare(a.displayName, b.displayName)
                return title == .orderedSame ? a.id.uuidString < b.id.uuidString : title == .orderedAscending
            }
            return self == .oldest ? a.createdAt < b.createdAt : a.createdAt > b.createdAt
        }
    }
}

enum ShelfFilter: String, CaseIterable {
    var displayTitle: String { L10n.text(rawValue) }

    case all = "全部", comics = "漫画", pdf = "PDF", books = "电子书"
}

enum LibraryScope: Hashable {
    case all
    case uncategorized
    case recent
    case unavailable
    case folder(UUID)
}

@MainActor
@Observable
final class LibraryStore {
    private let repository: any ShelfRepository
    private let syncService: (any ManagedLibrarySyncing)?
    private let mutationService: ManagedLibraryMutationService?
    private(set) var items: [ShelfItem] = [] {
        didSet { orderCache.removeAll(keepingCapacity: true) }
    }
    @ObservationIgnored private var orderCache: [ShelfSort: [ShelfItem]] = [:]

    // Use one ordered snapshot across scopes. Never compare hundreds of paths
    // again on every drag update, button press or search keystroke.
    private func orderedItems(_ order: ShelfSort) -> [ShelfItem] {
        let snapshot = items
        if let ordered = orderCache[order] { return ordered }
        let ordered = order.ordered(snapshot)
        orderCache[order] = ordered
        return ordered
    }

    var homeBooks: [ShelfItem] {
        orderedItems(.recent).filter { $0.status == .available }
    }
    private(set) var folders: [ShelfFolder] = []
    private(set) var ignoredSources: [ManagedSourcePreference] = []
    private(set) var managedPathsByItemID: [UUID: String] = [:]
    private(set) var browseHierarchy = ManagedLibraryHierarchy(entries: [])
    private(set) var managedHierarchy = ManagedLibraryHierarchy(entries: [])
    private(set) var isSynchronizing = false
    private var synchronizationPending = false
    private let coalesceProgress: Bool
    @ObservationIgnored private var latest: (item: UUID, value: ReadingProgress, date: Date)?
    @ObservationIgnored private var progressTimer: Task<Void, Never>?
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    var selectedScope: LibraryScope = .all
    var selectedManagedPath: String? {
        didSet { if oldValue != selectedManagedPath { includeSubfolders = false } }
    }
    var includeSubfolders = false

    func showImportedFolder(_ path: String) {
        selectedManagedPath = path
        includeSubfolders = true
        directorySort = .source
    }
    var searchText = ""
    var sort: ShelfSort = .newest
    var directorySort = ShelfSort.source
    var filter: ShelfFilter = .all
    private(set) var generation = 0
    private(set) var unavailableCounts: Set<UUID> = []

    var deskBooks: [ShelfItem] {
        ShelfSort.recent.ordered(items.filter {
            $0.status == .available && $0.readingProgress?.isFinished == false
        })
    }

    func editBook(id: UUID, name: String, cover: CoverChange) async throws {
        try await repository.editBook(id: id, name: name, cover: cover)
        try await load()
    }

    // One document at a time. File access and PDFKit text extraction run outside MainActor.
    func indexStatistics() async {
        let pending = items.filter { $0.status == .available && $0.supportsTextCount && $0.archiveLink == nil && $0.characterCount == nil }
        for item in pending {
            guard !Task.isCancelled else { return }
            do {
                let stats = try await BookStatistics.inspect(item, repository: repository)
                try Task.checkCancellation()
                try await repository.saveStatistics(id: item.id, fingerprint: item.fileFingerprint, statistics: stats)
                guard let index = items.firstIndex(where: { $0.id == item.id && $0.fileFingerprint == item.fileFingerprint })
                else { continue }
                items[index].characterCount = stats.characters
                items[index].totalPages = stats.pages
                unavailableCounts.remove(item.id)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { unavailableCounts.insert(item.id) }
            }
        }
    }
    var lastError: String?
    var syncSummary: String?
    var missingCount = 0
    var uncertainCount = 0
    var hasNameMatches = false

    func checkForNameMatches(imported: Set<UUID>) {
        guard !imported.isEmpty else { return }
        let groups = Dictionary(grouping: items.filter { $0.sample == nil }, by: LibraryInspection.nameKey)
        hasNameMatches = groups.values.contains { group in
            group.count > 1 && group.contains { imported.contains($0.id) }
        }
    }

    func inspectLibrary(full: Bool) async throws -> LibraryReport {
        let report = try await LibraryInspection(repository: repository, managedRoot: mutationService?.rootURL)
            .scan(items: items, managedPaths: managedPathsByItemID, full: full)
        try Task.checkCancellation()
        if !report.changes.isEmpty {
            try await repository.applySourceChecks(report.changes)
            try await load()
        }
        return report
    }

    func checkOnOpen() async {
        let previous = Set(items.map(\.id))
        await synchronize()
        guard !Task.isCancelled else { return }
        checkForNameMatches(imported: Set(items.map(\.id)).subtracting(previous))
        do {
            let report = try await inspectLibrary(full: false)
            missingCount = report.missing.count
            uncertainCount = report.uncertain.count
        } catch { report(error) }
    }

    init(
        repository: any ShelfRepository,
        syncService: (any ManagedLibrarySyncing)? = nil,
        mutationService: ManagedLibraryMutationService? = nil,
        coalesceProgress: Bool = false
    ) {
        self.coalesceProgress = coalesceProgress
        self.repository = repository
        self.syncService = syncService
        self.mutationService = mutationService
    }

    // Earlier imports set lastOpenedAt even for unread books.
    var continueReading: ShelfItem? {
        guard selectedScope == .all, selectedManagedPath == nil, searchText.isEmpty else { return nil }
        return items.lazy.filter {
            $0.status == .available && $0.readingProgress?.isFinished == false
        }.max { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }
    }

    func recordReading(itemID: UUID, progress: ReadingProgress) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        let date = Date.now
        items[index].lastOpenedAt = date
        items[index].readingProgress = progress
        if items[index].totalPages == nil { items[index].totalPages = progress.pageCount }
        if let latest, latest.item != itemID { commitProgress() }
        latest = (itemID, progress, date)
        guard coalesceProgress else { commitProgress(); return }
        // A bounded window also saves during continuous scrubbing or key repeat.
        guard progressTimer == nil else { return }
        progressTimer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
            self?.commitProgress()
        }
    }

    func commitProgress() {
        progressTimer?.cancel()
        progressTimer = nil
        guard let (itemID, progress, date) = latest else { return }
        latest = nil
        let previous = pendingWrite
        pendingWrite = Task { [weak self, repository] in
            await previous?.value
            do {
                try await repository.recordReading(itemID: itemID, progress: progress, at: date)
            } catch {
                self?.report(error)
            }
        }
    }

    func flushReadingProgress() async {
        commitProgress()
        await pendingWrite?.value
    }

    struct DirectoryListing {
        struct Folder: Identifiable {
            let id: String
            let name: String
            let count: Int
        }
        let folders: [Folder]
        let books: [ShelfItem]
    }

    // Only a specific directory groups its direct children. The all-files grid,
    // search and filters include every matching book at every depth.
    var listing: DirectoryListing {
        let matches = visibleItems
        guard let selectedManagedPath, searchText.isEmpty, filter == .all
        else { return DirectoryListing(folders: [], books: matches) }
        let prefix = selectedManagedPath + "/"
        var counts = [String: Int]()
        var direct: [ShelfItem] = []
        for book in matches {
            let path = managedPathsByItemID[book.id] ?? book.directoryPath ?? ""
            let rest = path.dropFirst(prefix.count)
            if let separator = rest.firstIndex(of: "/") {
                counts[String(rest[..<separator]), default: 0] += 1
            } else {
                direct.append(book)
            }
        }
        direct.removeAll { book in
            guard let path = managedPathsByItemID[book.id] ?? book.directoryPath,
                  path != selectedManagedPath, let count = counts[book.originalFileName] else { return false }
            counts[book.originalFileName] = count + 1
            return true
        }
        let comparator = NaturalPathSort()
        let folders = counts.map { DirectoryListing.Folder(id: prefix + $0.key, name: $0.key, count: $0.value) }
            .sorted { comparator.compare($0.name, $1.name) == .orderedAscending }
        return DirectoryListing(folders: folders, books: includeSubfolders ? matches : direct)
    }

    var visibleItems: [ShelfItem] {
        let order = selectedManagedPath == nil ? (selectedScope == .recent ? ShelfSort.recent : sort) : directorySort
        let scoped = scopedItems(in: orderedItems(order))
        switch filter {
        case .all: return scoped
        case .comics: return scoped.filter(\.isComic)
        case .pdf: return scoped.filter { $0.format == .pdf }
        case .books: return scoped.filter { $0.format.isBookText || $0.format.isWordDocument }
        }
    }

    private func scopedItems(in items: [ShelfItem]) -> [ShelfItem] {
        if let selectedManagedPath {
            let prefix = selectedManagedPath + "/"
            return searched(
                items.filter { item in
                    guard let path = managedPathsByItemID[item.id] ?? item.directoryPath else { return false }
                    return path == selectedManagedPath || path.hasPrefix(prefix)
                }
            )
        }

        let scoped: [ShelfItem]
        switch selectedScope {
        case .all:
            scoped = items
        case .uncategorized:
            scoped = items.filter { $0.folderID == nil }
        case .recent:
            scoped = items.filter { $0.readingProgress != nil }
        case .unavailable:
            scoped = items.filter { $0.status == .unavailable }
        case .folder(let id):
            scoped = items.filter { $0.folderID == id }
        }

        return searched(scoped)
    }

    var managedFolderPaths: [String] {
        managedHierarchy.folderPaths
    }

    private func searched(_ candidates: [ShelfItem]) -> [ShelfItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return candidates }
        let matchingFolders = Set(folders.filter { $0.name.localizedStandardContains(query) }.map(\.id))
        return candidates.filter {
            $0.displayName.localizedStandardContains(query) ||
                $0.originalFileName.localizedStandardContains(query) ||
                (managedPathsByItemID[$0.id] ?? $0.directoryPath)?.localizedStandardContains(query) == true ||
                $0.folderID.map(matchingFolders.contains) == true
        }
    }

    func load() async throws {
        await flushReadingProgress()
        try Task.checkCancellation()
        async let loadedItems = repository.items()
        async let loadedFolders = repository.folders()
        async let loadedIgnoredSources = repository.ignoredManagedSources()
        async let loadedManagedSources = repository.managedSources()
        let (items, folders, ignoredSources, managedSources) = try await (
            loadedItems,
            loadedFolders,
            loadedIgnoredSources,
            loadedManagedSources
        )
        try Task.checkCancellation()
        self.items = items
        generation += 1
        self.folders = folders
        self.ignoredSources = ignoredSources
        rebuildManagedHierarchy(items: items, sources: managedSources)
    }

    func synchronize() async {
        guard !Task.isCancelled else { return }
        guard !isSynchronizing else {
            synchronizationPending = true
            return
        }
        isSynchronizing = true
        defer { isSynchronizing = false }
        // The scanner runs independently of the presenting view. Finish its
        // database refresh in the same store-owned lifetime, even if SwiftUI
        // cancels the original pull-to-refresh or presents the reader.
        await Task { await refreshLibrary() }.value
    }

    private func refreshLibrary() async {
        guard let syncService else {
            do {
                try await load()
            } catch {
                report(error)
            }
            return
        }

        repeat {
            synchronizationPending = false
            let result = await syncService.synchronize()
            do {
                try await load()
                if !result.failures.isEmpty {
                    syncSummary = L10n.text(
                        "新增 %@，更新 %@，跳过 %@，失败 %@。",
                        String(result.importedCount), String(result.updatedCount),
                        String(result.skippedCount), String(result.failures.count)
                    )
                } else {
                    syncSummary = nil
                }
            } catch {
                report(error)
            }
        } while synchronizationPending
    }

    func restoreIgnoredSource(relativePath: String) async throws {
        try await repository.restoreManagedSource(relativePath: relativePath)
        await synchronize()
    }

    func clearIgnoredSource(relativePath: String) async throws {
        try await repository.restoreManagedSource(relativePath: relativePath)
        try await load()
    }

    func saveCategory(_ folder: ShelfFolder, adding: Set<UUID> = [], removing: Set<UUID> = []) async throws {
        try await repository.save(folder: folder, adding: adding, removing: removing)
        try await load()
    }

    func deleteCategory(_ folder: ShelfFolder) async throws {
        try await repository.deleteFolder(id: folder.id)
        try await load()
        if selectedScope == .folder(folder.id) { selectedScope = .all }
    }

    var currentCategory: ShelfFolder? {
        guard selectedManagedPath == nil, case .folder(let id) = selectedScope else { return nil }
        return folders.first { $0.id == id }
    }

    var categoryCounts: [UUID: Int] {
        items.reduce(into: [:]) { counts, item in
            if let id = item.folderID { counts[id, default: 0] += 1 }
        }
    }

    func rename(itemID: UUID, to name: String) async throws {
        try await repository.rename(itemID: itemID, displayName: name)
        try await load()
    }

    func renameManagedFile(item: ShelfItem, to name: String) async throws {
        guard let mutationService else {
            throw ManagedLibraryMutationError.missingManagedSource
        }
        _ = try await mutationService.rename(item: item, to: name)
        try await load()
    }

    func moveManagedFile(
        item: ShelfItem,
        toRelativeDirectory relativeDirectory: String?
    ) async throws {
        guard let mutationService else {
            throw ManagedLibraryMutationError.missingManagedSource
        }
        _ = try await mutationService.move(
            item: item,
            toRelativeDirectory: relativeDirectory
        )
        try await load()
    }

    func move(itemIDs: [UUID], to folderID: UUID?) async throws {
        try await repository.move(itemIDs: itemIDs, to: folderID)
        try await load()
    }

    func importArchive(_ source: SevenZipSource, password: String,
                       progress: ArchiveProgress) async throws -> SevenZipCatalogue {
        let catalogue = try await source.preview(password: password, verifyingImport: progress)
        try Task.checkCancellation()
        let books = try await ArchiveShelfLink.contents(source: source, books: catalogue.books)
        try await repository.insertArchiveBooks(books)
        try await load()
        return catalogue
    }

    func relocateArchive(_ original: ShelfItem, to url: URL) async throws {
        guard let link = original.archiveLink, let id = original.activeSourceID,
              var stored = try await repository.source(id: id) else { throw SevenZipFailure.invalid }
        let target = SevenZipSource(first: url, grants: [url])
        guard target.isZIP || target.isRAR || SevenZipSource.single(url) || (target.split && SevenZipSource.partBase(url) != nil)
        else { throw SevenZipFailure.invalid }
        let rebound = try link.rebound(to: target).encode()
        var item = original
        item.rebindSource(originalFileName: url.lastPathComponent, bookmarkData: rebound, fingerprint: item.fileFingerprint)
        stored.bookmarkData = rebound
        stored.displayLocation = url.lastPathComponent + "/" + link.title
        stored.availability = .available
        stored.updatedAt = .now
        try await repository.saveRelocation(item: item, source: stored)
        // A replacement file must not inherit a previously saved password.
        try? ArchiveKeychain.remove(id: original.id)
    }

    func remove(itemIDs: [UUID]) async throws {
        let removing = Set(itemIDs)
        for item in items where removing.contains(item.id) && item.archiveLink != nil {
            try? ArchiveKeychain.remove(id: item.id)
        }
        try await repository.remove(itemIDs: itemIDs)
        try await load()
    }

    func markUnavailable(itemID: UUID) async throws {
        try await repository.markUnavailable(itemID: itemID)
        try await load()
    }

    func refreshAfterRelocation() async throws {
        try await load()
    }

    func report(_ error: Error) {
        guard !(error is CancellationError) else { return }
        lastError = error.localizedDescription
    }

    private func rebuildManagedHierarchy(
        items: [ShelfItem],
        sources: [ContentSource]
    ) {
        let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var paths: [UUID: String] = [:]
        for source in sources {
            guard let item = itemsByID[source.shelfItemID],
                  item.activeSourceID == source.id,
                  let path = source.managedRelativePath,
                  paths[source.shelfItemID] == nil
            else {
                continue
            }
            paths[source.shelfItemID] = path
        }

        managedPathsByItemID = paths
        managedHierarchy = ManagedLibraryHierarchy(
            entries: paths.compactMap { itemID, relativePath in
                guard let item = itemsByID[itemID] else { return nil }
                return ManagedLibraryHierarchy.Entry(
                    itemID: itemID,
                    relativePath: relativePath,
                    isDirectory: item.sourceKind == .imageDirectory
                )
            }
        )
        let external = items.compactMap { book -> ManagedLibraryHierarchy.Entry? in
            guard let path = book.directoryPath, path.contains("/") else { return nil }
            return .init(itemID: book.id, relativePath: path, isDirectory: false)
        }
        browseHierarchy = external.isEmpty ? managedHierarchy : ManagedLibraryHierarchy(
            entries: external + paths.map {
                .init(itemID: $0.key, relativePath: $0.value, isDirectory: itemsByID[$0.key]?.sourceKind == .imageDirectory)
            }
        )
        if let selectedManagedPath,
           !browseHierarchy.folderPaths.contains(selectedManagedPath) {
            self.selectedManagedPath = nil
        }
    }
}
