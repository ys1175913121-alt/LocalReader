import XCTest
@testable import LocalReader

@MainActor
final class PrivacyTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testRetryDeadlineSurvivesRecreationAndResetsOnSuccessAndDeletion() async throws {
        let dir = try temp()
        let window = UUID()
        var clock = Date.now
        func controller() -> PrivacyController {
            PrivacyController(support: dir, publicRoot: dir, now: { clock })
        }
        let vault = PrivateVault(support: dir)
        let secret = UUID().uuidString
        _ = try vault.open(password: secret, confirmation: secret, id: window)
        vault.close(id: window)
        func rejected(_ controller: PrivacyController, input: String) async throws {
            do {
                try await controller.enter(window: window, password: input, confirmation: nil)
                XCTFail("Unexpected unlock")
            } catch PrivacyError.invalidPassword {}
        }
        for _ in 0..<4 { try await rejected(controller(), input: UUID().uuidString) }
        XCTAssertLessThan(controller().retryAfter, clock)
        try await rejected(controller(), input: UUID().uuidString)
        let deadline = try vault.attempts().load().deadline
        XCTAssertEqual(deadline.timeIntervalSince(clock), 30, accuracy: 0.01)
        clock = deadline.addingTimeInterval(-1)
        try await rejected(controller(), input: secret)
        clock = deadline
        let unlocked = controller()
        try await unlocked.enter(window: window, password: secret, confirmation: nil)
        XCTAssertNotNil(unlocked.library(for: window))
        let store = try vault.attempts()
        XCTAssertEqual(try store.load().failures, 0)
        unlocked.lock(window: window)
        while unlocked.busy { await Task.yield() }
        try store.save(.init(failures: 5, deadline: clock.addingTimeInterval(30)))
        XCTAssertGreaterThan(controller().retryAfter, clock)
        try controller().delete()
        XCTAssertEqual(try store.load().failures, 0)
        XCTAssertFalse(controller().configured)
    }

    func testSetupConfirmationAndNoPublicScannerOverlap() throws {
        let folder = try temp()
        let root = folder.appendingPathComponent("Books")
        let password = UUID().uuidString
        XCTAssertThrowsError(try PrivateVault.validate(password, confirmation: UUID().uuidString))
        XCTAssertThrowsError(try PrivateVault.validate("  ", confirmation: "  "))
        XCTAssertNoThrow(try PrivateVault.validate(password, confirmation: password))
        XCTAssertThrowsError(try PrivateVault.validateSource(folder, publicRoot: root))
        XCTAssertThrowsError(try PrivateVault.validateSource(root, publicRoot: root))
        XCTAssertThrowsError(try PrivateVault.validateSource(root.appendingPathComponent("Comic/a.pdf"), publicRoot: root))
        XCTAssertNoThrow(try PrivateVault.validateSource(folder.appendingPathComponent("Books2/a.pdf"), publicRoot: root))
    }

    func testPrivateCatalogAndHistorySurviveOnlyAuthenticatedReentry() async throws {
        let root = try temp()
        let publicBooks = root.appendingPathComponent("Books")
        try FileManager.default.createDirectory(at: publicBooks, withIntermediateDirectories: true)
        let standard = ReaderLibrary(database: try AppDatabase.inMemory(), managedRoot: publicBooks)
        let publicURL = root.appendingPathComponent("Public.pdf")
        try FileManager.default.copyItem(at: SampleBook.moon.url, to: publicURL)
        let publicResult = try await standard.importer.open(url: publicURL, mode: .addToShelf)
        let pub = try XCTUnwrap(publicResult.shelfItem)
        try await standard.repository.recordReading(itemID: pub.id, progress: XCTUnwrap(ReadingProgress(pageIndex: 1, pageCount: 5)), at: .now)

        let privateURL = root.appendingPathComponent("OnlyInside.cbz")
        try FileManager.default.copyItem(at: SampleBook.night.url, to: privateURL)
        let controller = PrivacyController(support: root, publicRoot: publicBooks)
        let window = UUID(), other = UUID()
        let secret = UUID().uuidString
        XCTAssertNil(controller.active)
        try await controller.enter(window: window, password: secret, confirmation: secret)
        let privateBooks = try XCTUnwrap(controller.library(for: window))
        XCTAssertNil(controller.library(for: other))
        XCTAssertThrowsError(try controller.delete())
        await privateBooks.store.synchronize()
        XCTAssertTrue(privateBooks.store.items.isEmpty)
        let result = try await privateBooks.importer.open(url: privateURL, mode: .addToShelf)
        let item = try XCTUnwrap(result.shelfItem)
        let first = try await privateBooks.repository.manifest(shelfItemID: item.id)?.pages.first
        let image = try await privateBooks.pages.loadPage(rootURL: privateURL, page: XCTUnwrap(first),
                                                        targetPixelSize: CGSize(width: 80, height: 100))
        XCTAssertGreaterThan(image.cgImage.width, 0)
        XCTAssertNil(privateBooks.pages.archiveLoader.cache)
        try await privateBooks.store.editBook(id: item.id, name: "OnlyHere", cover: .replace(Data([1, 2, 3])))
        privateBooks.store.recordReading(itemID: item.id, progress: try XCTUnwrap(ReadingProgress(pageIndex: 1, pageCount: 4)))
        controller.lock(window: other)
        XCTAssertNotNil(controller.active)
        controller.lock(window: window)
        XCTAssertNil(controller.active)
        while controller.busy { await Task.yield() }
        let storage = root.appendingPathComponent("PrivateLibrary/vault")
        let bytes = try Data(contentsOf: storage)
        XCTAssertNil(bytes.range(of: Data("OnlyHere".utf8)))
        XCTAssertNil(bytes.range(of: Data("OnlyInside".utf8)))
        XCTAssertNil(bytes.range(of: Data(secret.utf8)))
        await standard.store.synchronize()
        standard.store.selectedScope = .recent
        XCTAssertEqual(standard.store.visibleItems.map(\.id), [pub.id])
        standard.store.searchText = "Only"
        XCTAssertTrue(standard.store.visibleItems.isEmpty)
        XCTAssertEqual(standard.store.homeBooks.map(\.id), [pub.id])

        do {
            try await controller.enter(window: window, password: UUID().uuidString, confirmation: nil)
            XCTFail("Incorrect password accepted")
        } catch PrivacyError.invalidPassword {}
        XCTAssertNil(controller.active)
        try await controller.enter(window: window, password: secret, confirmation: nil)
        let reopened = try XCTUnwrap(controller.active)
        try await reopened.store.load()
        reopened.store.selectedScope = .recent
        XCTAssertEqual(reopened.store.visibleItems.map(\.displayName), ["OnlyHere"])
        XCTAssertEqual(reopened.store.visibleItems.first?.readingProgress?.pageIndex, 1)
        let session = try await reopened.reader.prepare(itemID: item.id)
        XCTAssertEqual(session.id, item.id)
        try await reopened.store.rename(itemID: item.id, to: "Updated")
        controller.lock(window: window)
        while controller.busy { await Task.yield() }
        let afterRestart = PrivacyController(support: root, publicRoot: publicBooks)
        XCTAssertTrue(afterRestart.configured)
        XCTAssertNil(afterRestart.active)
        try afterRestart.delete()
        XCTAssertFalse(afterRestart.configured)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: privateURL.path))
        do {
            try await reopened.store.rename(itemID: item.id, to: "Late")
            XCTFail("A closed session wrote to disk")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.path))
        let replacement = UUID().uuidString
        try await afterRestart.enter(window: other, password: replacement, confirmation: replacement)
        let clean = try XCTUnwrap(afterRestart.active)
        try await clean.store.load()
        XCTAssertTrue(clean.store.items.isEmpty)
        XCTAssertTrue(clean.store.homeBooks.isEmpty)
        try await standard.store.load()
        XCTAssertEqual(standard.store.items.first?.readingProgress?.pageIndex, 1)
    }
}
