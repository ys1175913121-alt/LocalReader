import Foundation

enum ManagedSourcePreferenceState: String, Codable, Sendable {
    case ignored
}

struct ManagedSourcePreference: Identifiable, Equatable, Sendable {
    var id: String { relativePath }

    let relativePath: String
    let state: ManagedSourcePreferenceState
    let displayName: String
    let ignoredAt: Date
}
