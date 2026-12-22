import Foundation

enum ManagedRelativePathError: Error, Equatable {
    case invalidPath
}

struct ManagedRelativePath: Hashable, Codable, Sendable {
    let value: String

    init(_ rawValue: String) throws {
        let rawComponents = rawValue.split(
            separator: "/",
            omittingEmptySubsequences: false
        )
        let standardized = NSString(string: rawValue).standardizingPath
        let standardizedComponents = standardized.split(
            separator: "/",
            omittingEmptySubsequences: false
        )
        guard !rawValue.isEmpty,
              !rawValue.hasPrefix("/"),
              !rawComponents.contains(where: Self.isInvalidComponent),
              !standardized.isEmpty,
              !standardizedComponents.contains(where: Self.isInvalidComponent)
        else {
            throw ManagedRelativePathError.invalidPath
        }
        value = standardizedComponents.joined(separator: "/")
    }

    private static func isInvalidComponent(_ component: Substring) -> Bool {
        component.isEmpty || component == "." || component == ".."
    }
}
