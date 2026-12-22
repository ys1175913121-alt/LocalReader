import XCTest
@testable import LocalReader

final class SecurityScopeTests: XCTestCase {
    func testStopsAccessAfterSuccessfulRead() throws {
        let manager = ScopeManagerSpy(startResult: true)
        let scope = SecurityScope(manager: manager)

        let value = try scope.withAccess(to: URL(fileURLWithPath: "/tmp/a")) { _ in 42 }

        XCTAssertEqual(value, 42)
        XCTAssertEqual(manager.events, [.start, .stop])
    }

    func testStopsAccessAfterThrownRead() {
        let manager = ScopeManagerSpy(startResult: true)
        let scope = SecurityScope(manager: manager)

        XCTAssertThrowsError(
            try scope.withAccess(to: URL(fileURLWithPath: "/tmp/a")) { _ in
                throw TestError.failed
            }
        )
        XCTAssertEqual(manager.events, [.start, .stop])
    }
}

private enum TestError: Error {
    case failed
}

private final class ScopeManagerSpy: SecurityScopeManaging, @unchecked Sendable {
    enum Event: Equatable {
        case start
        case stop
    }

    let startResult: Bool
    var events: [Event] = []

    init(startResult: Bool) {
        self.startResult = startResult
    }

    func start(_ url: URL) -> Bool {
        events.append(.start)
        return startResult
    }

    func stop(_ url: URL) {
        events.append(.stop)
    }
}
