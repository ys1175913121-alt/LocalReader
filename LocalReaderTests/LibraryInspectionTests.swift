import Foundation
import XCTest
@testable import LocalReader

final class LibraryInspectionTests: XCTestCase {
    private struct PathCoder: BookmarkCoding {
        func encode(url: URL) throws -> Data { Data(url.path.utf8) }
        func resolve(data: Data) throws -> (url: URL, isStale: Bool) {
            if data.isEmpty { throw CocoaError(.fileReadNoPermission) }
            return (URL(fileURLWithPath: String(decoding: data, as: UTF8.self)), false)
        }
    }

    private func book(_ url: URL) throws -> ShelfItem {
        var item = ShelfItem.fixture(id: UUID(), originalFileName: url.lastPathComponent)
        item.bookmarkData = try PathCoder().encode(url: url)
        return item
    }

    func testBulkSelectionKeepsOnePerGroupAndExcludesMissingAndOfflineEntries() {
        let books = (0..<10).map { _ in ShelfItem.fixture(id: UUID()) }
        var report = LibraryReport()
        report.duplicates = [.init(id: "a", books: Array(books[0...2])), .init(id: "b", books: Array(books[3...4]))]
        report.sameNames = [.init(id: "one", books: [books[5], books[0]]),
                            .init(id: "two", books: Array(books[6...7]))]
        report.missing = [books[8]]
        report.uncertain = [books[9]]
        let all = report.selectAll(from: report.suggestions)
        XCTAssertEqual(all, Set([1, 2, 4, 5, 7].map { books[$0].id }))
        XCTAssertEqual(report.eligible(all, after: report), all)
        XCTAssertEqual(report.selectAll(from: all), all)
        let names = report.selectAll(from: report.suggestions, namesOnly: true)
        XCTAssertTrue(report.keepsOnePerGroup(names))
        XCTAssertFalse(names.contains(books[0].id))
        XCTAssertTrue(report.selectAll(from: [books[8].id]).contains(books[8].id))
        let changedKeeper = report.selectAll(from: [books[0].id])
        XCTAssertFalse(changedKeeper.contains(books[1].id))
        XCTAssertTrue(report.keepsOnePerGroup(changedKeeper))
    }

    func testFullContentsAndFilenameAreIndependentAndKeeperIsProtected() async throws {
        let repo = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let audit = LibraryInspection(repository: repo, coder: PathCoder())
        let a = try fixtureURL("Issue.pdf"), b = try fixtureURL("Issue.pdf"), c = try fixtureURL("Copy.pdf")
        let prefix = Data(repeating: 65, count: 1_048_576)
        try (prefix + Data([1])).write(to: a)
        try (prefix + Data([2])).write(to: b)
        try (prefix + Data([1])).write(to: c)
        var first = try book(a)
        first.lastOpenedAt = .now
        first.rename(to: "My note")
        let second = try book(b), copy = try book(c)
        let books = [copy, second, first]
        let quick = try await audit.scan(items: books, managedPaths: [:], full: false)
        XCTAssertTrue(quick.isEmpty)
        let result = try await audit.scan(items: books, managedPaths: [:], full: true)
        XCTAssertEqual(result.duplicates.first?.books.map(\.id), [first.id, copy.id])
        XCTAssertEqual(result.sameNames.first?.books.map(\.id), [first.id, second.id])
        XCTAssertEqual(result.suggestions, [copy.id])
        XCTAssertEqual(result.eligible([copy.id, second.id], after: result), [copy.id, second.id])
        XCTAssertTrue(result.eligible([first.id, copy.id], after: result).isEmpty)
        try Data("changed".utf8).write(to: c)
        let changed = try await audit.scan(items: books, managedPaths: [:], full: true)
        XCTAssertTrue(result.eligible([copy.id], after: changed).isEmpty)
    }

    func testMissingAndTemporaryAccessFailureAreSeparateAndRestorationCancelsRemoval() async throws {
        let repo = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let audit = LibraryInspection(repository: repo, coder: PathCoder())
        let url = try fixtureURL("Removed.pdf")
        try FileManager.default.removeItem(at: url)
        let missing = try book(url), denied = ShelfItem.fixture(id: UUID())
        let result = try await audit.scan(items: [missing, denied], managedPaths: [:], full: false)
        XCTAssertEqual(result.missing.map(\.id), [missing.id])
        XCTAssertEqual(result.uncertain.map(\.id), [denied.id])
        XCTAssertTrue(result.suggestions.isEmpty)
        XCTAssertFalse(LibraryInspection.isMissing(CocoaError(.fileNoSuchFile), url: URL(fileURLWithPath: "/Volumes/Offline/a.pdf")))
        try Data("restored".utf8).write(to: url)
        let restored = try await audit.scan(items: [missing], managedPaths: [:], full: false)
        XCTAssertTrue(result.eligible([missing.id], after: restored).isEmpty)
    }

    func testSystemBookmarkTracksLocalRenameThenDetectsLoss() async throws {
        let repo = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let old = try fixtureURL("Original.pdf")
        let moved = old.deletingLastPathComponent().appendingPathComponent("Renamed.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: old)
        let service = FileImportService(repository: repo, bookmarkCoder: SystemBookmarkCoder())
        let imported = try await service.open(url: old, mode: .addToShelf)
        let item = try XCTUnwrap(imported.shelfItem)
        try await repo.rename(itemID: item.id, displayName: "Keep this")
        try FileManager.default.moveItem(at: old, to: moved)
        let audit = LibraryInspection(repository: repo)
        let renamed = try await audit.scan(items: [item], managedPaths: [:], full: false)
        try await repo.applySourceChecks(renamed.changes)
        let books = try await repo.items()
        XCTAssertEqual(books.first?.originalFileName, "Renamed.pdf")
        XCTAssertEqual(books.first?.displayName, "Keep this")
        try FileManager.default.removeItem(at: moved)
        let lost = try await audit.scan(items: books, managedPaths: [:], full: false)
        XCTAssertEqual(lost.missing.map(\.id), [item.id])
    }

    func testNestedImageBooksAreCheckedIndividually() async throws {
        let repo = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for path in ["A/01", "B/01"] {
            try writeTestPNG(to: root.appendingPathComponent(path + "/1.png"))
        }
        let importer = DirectoryImportService(repository: repo, bookmarkCoder: PathCoder())
        _ = try await importer.importTree(url: root)
        let items = try await repo.items()
        let audit = LibraryInspection(repository: repo, coder: PathCoder())
        let full = try await audit.scan(items: items, managedPaths: [:], full: true)
        XCTAssertTrue(full.duplicates.isEmpty)
        XCTAssertEqual(full.sameNames.count, 1)
        try FileManager.default.removeItem(at: root.appendingPathComponent("A/01"))
        let checked = try await audit.scan(items: items, managedPaths: [:], full: false)
        XCTAssertEqual(checked.missing.count, 1)
        XCTAssertTrue(checked.missing.first?.directoryPath?.hasSuffix("/A/01") == true)
    }

    func testSplitArchiveDoesNotTreatChaptersAsDuplicates() async throws {
        let repo = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let url = try fixtureURL("Series.cbz")
        let books = try ["A", "B"].map { chapter in
            var item = try book(url)
            item.sourceKind = .archive
            item.directoryPath = "Series.cbz/" + chapter
            return item
        }
        let report = try await LibraryInspection(repository: repo, coder: PathCoder())
            .scan(items: books, managedPaths: [:], full: true)
        XCTAssertTrue(report.isEmpty)
    }

    func testResolvedRenameKeepsConcurrentCustomTitleAndProgressAndDoesNotDeleteSource() async throws {
        let repo = GRDBShelfRepository(database: try AppDatabase.inMemory())
        let a = try fixtureURL("Before.pdf")
        try Data("%PDF-1.4\n%%EOF\n".utf8).write(to: a)
        let b = a.deletingLastPathComponent().appendingPathComponent("After.pdf")
        let service = FileImportService(repository: repo, bookmarkCoder: PathCoder())
        let imported = try await service.open(url: a, mode: .addToShelf)
        let item = try XCTUnwrap(imported.shelfItem)
        try FileManager.default.moveItem(at: a, to: b)
        let audit = LibraryInspection(repository: repo, coder: BookmarkCoderStub(resolvedURL: b))
        let report = try await audit.scan(items: [item], managedPaths: [:], full: false)
        try await repo.rename(itemID: item.id, displayName: "Memo")
        let progress = try XCTUnwrap(ReadingProgress(pageIndex: 6, pageCount: 20))
        try await repo.recordReading(itemID: item.id, progress: progress, at: .now)
        try await repo.applySourceChecks(report.changes)
        let saved = try await repo.item(id: item.id)
        XCTAssertEqual(saved?.originalFileName, "After.pdf")
        XCTAssertEqual(saved?.displayName, "Memo")
        XCTAssertEqual(saved?.readingProgress, progress)
        try await repo.remove(itemIDs: [item.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
    }
}
