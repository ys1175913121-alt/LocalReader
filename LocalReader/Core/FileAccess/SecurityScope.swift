import Foundation

protocol SecurityScopeManaging: AnyObject, Sendable {
    func start(_ url: URL) -> Bool
    func stop(_ url: URL)
}

final class SystemSecurityScopeManager: SecurityScopeManaging, @unchecked Sendable {
    func start(_ url: URL) -> Bool {
        url.startAccessingSecurityScopedResource()
    }

    func stop(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}

struct SecurityScope: Sendable {
    let manager: any SecurityScopeManaging

    static let system = SecurityScope(manager: SystemSecurityScopeManager())

    func withAccess<T>(to url: URL, perform body: (URL) throws -> T) rethrows -> T {
        let started = manager.start(url)
        defer {
            if started {
                manager.stop(url)
            }
        }
        return try body(url)
    }
}
