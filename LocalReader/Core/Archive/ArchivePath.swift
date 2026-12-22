import Foundation

enum ArchivePathError: Error, Equatable {
    case unsafe
}

struct ArchivePath: Equatable, Sendable {
    let value: String

    init(_ rawValue: String) throws {
        let normalized = rawValue.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(
            separator: "/",
            omittingEmptySubsequences: false
        ).map(String.init)
        guard !normalized.hasPrefix("/"),
              !normalized.contains("\0"),
              !components.isEmpty,
              components.allSatisfy({
                  !$0.isEmpty && $0 != "." && $0 != ".."
              })
        else {
            throw ArchivePathError.unsafe
        }
        value = components.joined(separator: "/")
    }

    var isMetadata: Bool {
        value.split(separator: "/").contains {
            $0 == "__MACOSX" || $0.hasPrefix(".")
        }
    }
}
