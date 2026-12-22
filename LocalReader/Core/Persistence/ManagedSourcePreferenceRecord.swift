import Foundation
import GRDB

struct ManagedSourcePreferenceRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "managedSourcePreference"

    static func databaseDateEncodingStrategy(
        for column: String
    ) -> DatabaseDateEncodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    static func databaseDateDecodingStrategy(
        for column: String
    ) -> DatabaseDateDecodingStrategy {
        .timeIntervalSinceReferenceDate
    }

    var relativePath: String
    var state: String
    var displayName: String
    var ignoredAt: Date

    init(_ preference: ManagedSourcePreference) {
        relativePath = preference.relativePath
        state = preference.state.rawValue
        displayName = preference.displayName
        ignoredAt = preference.ignoredAt
    }

    func domain() throws -> ManagedSourcePreference {
        guard let state = ManagedSourcePreferenceState(rawValue: state) else {
            throw RecordError.invalidRecord
        }
        return ManagedSourcePreference(
            relativePath: relativePath,
            state: state,
            displayName: displayName,
            ignoredAt: ignoredAt
        )
    }
}
