import Foundation
import UIKit
import XCTest
import ZIPFoundation
@testable import LocalReader

actor ShelfRepositorySpy: ShelfRepository {
    private(set) var savedItems: [ShelfItem]
    private(set) var savedFolders: [ShelfFolder]
    private(set) var savedSources: [ContentSource] = []
    private(set) var savedManifests: [PageManifest] = []
    private(set) var importedContents: [ImportedShelfContent] = []
    private(set) var ignoredSources: [ManagedSourcePreference] = []

    init(
        items: [ShelfItem] = [],
        folders: [ShelfFolder] = [],
        sources: [ContentSource] = [],
        ignoredSources: [ManagedSourcePreference] = []
    ) {
        savedItems = items
        savedFolders = folders
        savedSources = sources
        self.ignoredSources = ignoredSources
    }

    func save(item: ShelfItem) {
        savedItems.removeAll { $0.id == item.id }
        savedItems.append(item)
    }

    func editBook(id: UUID, name: String, cover: CoverChange) {
        guard let index = savedItems.firstIndex(where: { $0.id == id }) else { return }
        savedItems[index].rename(to: name)
    }
    func coverData(id: UUID, revision: String) -> Data? { nil }
    func saveStatistics(id: UUID, fingerprint: String, statistics: BookStatistics) {}

    func recordReading(itemID: UUID, progress: ReadingProgress, at date: Date) {
        guard let index = savedItems.firstIndex(where: { $0.id == itemID }) else { return }
        savedItems[index].readingProgress = progress
        savedItems[index].lastOpenedAt = date
    }

    func save(folder: ShelfFolder, adding: Set<UUID>, removing: Set<UUID>) {
        savedFolders.removeAll { $0.id == folder.id }
        savedFolders.append(folder)
        move(itemIDs: Array(adding), to: folder.id)
        move(itemIDs: savedItems.filter { $0.folderID == folder.id && removing.contains($0.id) }.map(\.id), to: nil)
    }

    func deleteFolder(id: UUID) {
        savedFolders.removeAll { $0.id == id }
        move(itemIDs: savedItems.filter { $0.folderID == id }.map(\.id), to: nil)
    }

    func insertArchiveBooks(_ books: [ImportedShelfContent]) {
        var existing = Set(savedItems.map(\.fileFingerprint))
        for book in books where existing.insert(book.item.fileFingerprint).inserted { save(importedContent: book) }
    }

    func saveDirectoryBooks(_ books: [ImportedShelfContent], replacing: UUID?) {
        for book in books { save(importedContent: book) }
    }

    func save(importedContent: ImportedShelfContent) {
        importedContents.append(importedContent)
        save(item: importedContent.item)
        savedSources.removeAll { $0.id == importedContent.source.id }
        savedSources.append(importedContent.source)
        if let manifest = importedContent.manifest {
            savedManifests.removeAll { $0.shelfItemID == manifest.shelfItemID }
            savedManifests.append(manifest)
        }
    }

    func saveRelocation(item: ShelfItem, source: ContentSource) {
        save(item: item)
        savedSources.removeAll { $0.id == source.id }
        savedSources.append(source)
    }

    func saveManagedMutation(
        item: ShelfItem,
        source: ContentSource,
        manifest: PageManifest?
    ) {
        save(item: item)
        savedSources.removeAll { $0.id == source.id }
        savedSources.append(source)
        if let manifest {
            savedManifests.removeAll { $0.shelfItemID == manifest.shelfItemID }
            savedManifests.append(manifest)
        }
    }

    func applySourceChecks(_ checks: [SourceCheck]) {
        for check in checks where check.missing { markUnavailable(itemID: check.item.id) }
    }

    func markUnavailable(itemID: UUID) {
        guard let itemIndex = savedItems.firstIndex(where: { $0.id == itemID }) else {
            return
        }
        savedItems[itemIndex].status = .unavailable
        guard let sourceID = savedItems[itemIndex].activeSourceID,
              let sourceIndex = savedSources.firstIndex(where: { $0.id == sourceID })
        else {
            return
        }
        savedSources[sourceIndex].availability = .unavailable
        savedSources[sourceIndex].updatedAt = .now
    }

    func markManagedSourceAvailable(itemID: UUID) {
        guard let itemIndex = savedItems.firstIndex(where: { $0.id == itemID }) else {
            return
        }
        guard let sourceIndex = savedSources.firstIndex(where: {
            $0.shelfItemID == itemID && $0.managedRelativePath != nil
        })
        else {
            return
        }
        savedItems[itemIndex].status = .available
        savedSources[sourceIndex].availability = .available
        savedSources[sourceIndex].updatedAt = .now
    }

    func item(id: UUID) -> ShelfItem? {
        savedItems.first { $0.id == id }
    }

    func source(id: UUID) -> ContentSource? {
        savedSources.first { $0.id == id }
    }

    func managedSources() -> [ContentSource] {
        savedSources.filter { $0.managedRelativePath != nil }
    }

    func ignoredManagedSources() -> [ManagedSourcePreference] {
        ignoredSources.sorted {
            if $0.ignoredAt == $1.ignoredAt {
                return $0.relativePath < $1.relativePath
            }
            return $0.ignoredAt > $1.ignoredAt
        }
    }

    func restoreManagedSource(relativePath: String) {
        ignoredSources.removeAll { $0.relativePath == relativePath }
    }

    func firstPage(shelfItemID: UUID, sourceID: UUID) -> PageRecord? {
        manifest(shelfItemID: shelfItemID)?.pages.first { $0.sourceID == sourceID && $0.pageIndex == 0 }
    }

    func manifest(shelfItemID: UUID) -> PageManifest? {
        savedManifests.first { $0.shelfItemID == shelfItemID }
    }

    func items() -> [ShelfItem] {
        savedItems
    }

    func folders() -> [ShelfFolder] {
        savedFolders
    }

    func rename(itemID: UUID, displayName: String) {
        guard let index = savedItems.firstIndex(where: { $0.id == itemID }) else { return }
        savedItems[index].rename(to: displayName)
    }

    func move(itemIDs: [UUID], to folderID: UUID?) {
        for index in savedItems.indices where itemIDs.contains(savedItems[index].id) {
            savedItems[index].move(to: folderID)
        }
    }

    func remove(itemIDs: [UUID]) {
        for item in savedItems where itemIDs.contains(item.id) {
            for source in savedSources where source.shelfItemID == item.id {
                guard let relativePath = source.managedRelativePath else { continue }
                ignoredSources.removeAll { $0.relativePath == relativePath }
                ignoredSources.append(
                    ManagedSourcePreference(
                        relativePath: relativePath,
                        state: .ignored,
                        displayName: item.displayName,
                        ignoredAt: .now
                    )
                )
            }
        }
        savedItems.removeAll { itemIDs.contains($0.id) }
        savedSources.removeAll { source in itemIDs.contains(source.shelfItemID) }
        savedManifests.removeAll { manifest in itemIDs.contains(manifest.shelfItemID) }
    }
}

extension ContentSource {
    static func managedFixture(
        item: ShelfItem,
        relativePath: String,
        id: UUID = UUID()
    ) -> ContentSource {
        ContentSource(
            id: id,
            shelfItemID: item.id,
            kind: item.sourceKind,
            bookmarkData: Data(relativePath.utf8),
            secretReference: nil,
            displayLocation: relativePath,
            managedRelativePath: relativePath,
            relativeOutputPath: nil,
            archiveAccessMode: item.sourceKind == .archive ? .direct : nil,
            availability: .available,
            createdAt: .now,
            updatedAt: .now
        )
    }
}

extension ShelfItem {
    static func fixture(
        id: UUID,
        createdAt: Date = .now,
        originalFileName: String = "sample.zip",
        format: FileFormat = .unknown,
        sourceKind: SourceKind = .localFile,
        readerKind: ReaderKind = .quickLook,
        activeSourceID: UUID? = nil,
        manifestRevision: Int = 0,
        indexStatus: IndexStatus = .idle
    ) -> ShelfItem {
        ShelfItem(
            id: id,
            bookmarkData: Data(),
            originalFileName: originalFileName,
            displayName: originalFileName,
            fileFingerprint: "fixture",
            format: format,
            sourceKind: sourceKind,
            readerKind: readerKind,
            activeSourceID: activeSourceID,
            manifestRevision: manifestRevision,
            indexStatus: indexStatus,
            folderID: nil,
            status: .available,
            lastOpenedAt: nil,
            createdAt: createdAt
        )
    }

    static func fixture(
        originalFileName: String = "sample.zip",
        sourceKind: SourceKind,
        readerKind: ReaderKind = .quickLook,
        format: FileFormat = .unknown,
        activeSourceID: UUID? = nil,
        manifestRevision: Int = 0,
        indexStatus: IndexStatus = .idle
    ) -> ShelfItem {
        fixture(
            id: UUID(),
            originalFileName: originalFileName,
            format: format,
            sourceKind: sourceKind,
            readerKind: readerKind,
            activeSourceID: activeSourceID,
            manifestRevision: manifestRevision,
            indexStatus: indexStatus
        )
    }
}

struct BookmarkCoderStub: BookmarkCoding {
    var resolvedURL = URL(fileURLWithPath: "/tmp/resolved")

    func encode(url: URL) throws -> Data {
        Data(url.path.utf8)
    }

    func resolve(data: Data) throws -> (url: URL, isStale: Bool) {
        (resolvedURL, false)
    }
}

func fixtureURL(_ name: String) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent(name)
    if ["cbz", "zip"].contains(url.pathExtension.lowercased()),
       name.lowercased() != "broken.cbz"
    {
        let archive = try Archive(url: url, accessMode: .create)
        let data = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52
        ])
        try archive.addEntry(
            with: "001.png",
            type: .file,
            uncompressedSize: Int64(data.count),
            compressionMethod: .deflate,
            provider: { position, size in
                let lower = Int(position)
                let upper = min(lower + size, data.count)
                return data.subdata(in: lower..<upper)
            }
        )
    } else if ["rar", "cbr"].contains(url.pathExtension.lowercased()) {
        try Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]).write(to: url)
    } else {
        try Data([0x50, 0x4B, 0x03, 0x04, 0, 0, 0, 0]).write(to: url)
    }
    return url
}

func writeTestPNG(to url: URL, color: UIColor = .black) throws {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2))
    let data = renderer.pngData { context in
        context.cgContext.setFillColor(color.cgColor)
        context.cgContext.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
    }
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try data.write(to: url)
}
