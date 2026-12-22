import GRDB
import XCTest
@testable import LocalReader

final class ManagedSourcePersistenceTests: XCTestCase {
    func testManagedSourcePreferenceRecordRoundTripsIgnoredStateAndDate() throws {
        let database = try AppDatabase.inMemory()
        let ignoredAt = Date(timeIntervalSinceReferenceDate: 123_456)
        let preference = ManagedSourcePreference(
            relativePath: "Album/Chapter 1",
            state: .ignored,
            displayName: "Chapter 1",
            ignoredAt: ignoredAt
        )

        try database.writer.write { db in
            try ManagedSourcePreferenceRecord(preference).insert(db)
        }
        let saved = try database.writer.read { db in
            try ManagedSourcePreferenceRecord.fetchOne(
                db,
                key: preference.relativePath
            )
        }

        XCTAssertEqual(preference.id, preference.relativePath)
        XCTAssertEqual(try XCTUnwrap(saved).domain(), preference)
    }

    func testContentSourceRecordRoundTripsManagedRelativePath() throws {
        let database = try AppDatabase.inMemory()
        let shelfItemID = UUID()
        let sourceID = UUID()
        let item = ShelfItem.fixture(
            id: shelfItemID,
            sourceKind: .archive,
            readerKind: .imagePages,
            activeSourceID: sourceID
        )
        let source = ContentSource(
            id: sourceID,
            shelfItemID: shelfItemID,
            kind: .archive,
            bookmarkData: nil,
            secretReference: nil,
            displayLocation: "Book.cbz",
            managedRelativePath: "Shelf/Book.cbz",
            relativeOutputPath: nil,
            archiveAccessMode: .direct,
            availability: .available,
            createdAt: Date(timeIntervalSinceReferenceDate: 123_456),
            updatedAt: Date(timeIntervalSinceReferenceDate: 123_789)
        )

        try database.writer.write { db in
            try ShelfItemRecord(item).insert(db)
            try ContentSourceRecord(source).insert(db)
        }
        let saved = try database.writer.read { db in
            try ContentSourceRecord.fetchOne(
                db,
                key: source.id.uuidString.lowercased()
            )
        }

        XCTAssertEqual(saved?.managedRelativePath, "Shelf/Book.cbz")
        XCTAssertEqual(try XCTUnwrap(saved).domain(), source)
    }
}
