import XCTest

@MainActor
final class PrivacyFlowUITests: XCTestCase {
    func testPrivateShelfLifecycle() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-with-samples", "-reset-library",
                               "-interface.language", "zh-Hans", "-AppleLanguages", "(zh-Hans)"]
        let secret = String(UUID().uuidString.prefix(8))
        func settings() {
            let button = app.buttons["open-settings"]
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            button.tap()
            let entry = app.buttons["settings-privacy"]
            XCTAssertTrue(entry.waitForExistence(timeout: 4))
            entry.tap()
            XCTAssertTrue(app.secureTextFields["privacy-password"].waitForExistence(timeout: 4))
        }
        func type(_ name: String, _ value: String) {
            let field = app.secureTextFields[name]
            field.tap()
            field.typeText(value)
        }
        func enter() { app.buttons["privacy-enter"].tap() }
        let lock = app.buttons["shelf-lock"]
        app.launch()
        settings()
        XCTAssertTrue(app.secureTextFields["privacy-confirm"].exists)
        let photo = XCTAttachment(screenshot: app.screenshot())
        photo.name = "privacy-setup"
        photo.lifetime = .keepAlways
        add(photo)
        type("privacy-password", secret)
        type("privacy-confirm", secret)
        enter()
        XCTAssertTrue(lock.waitForExistence(timeout: 7))
        XCTAssertTrue(app.buttons["empty-open-folder"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["desk-all-files"].exists)
        lock.tap()
        settings()
        XCTAssertFalse(app.secureTextFields["privacy-confirm"].exists)
        type("privacy-password", String(UUID().uuidString.prefix(8)))
        enter()
        XCTAssertTrue(app.staticTexts["privacy-error"].waitForExistence(timeout: 5))
        XCTAssertFalse(lock.exists)
        type("privacy-password", secret)
        enter()
        XCTAssertTrue(lock.waitForExistence(timeout: 6))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["desk-all-files"].waitForExistence(timeout: 7))
        XCTAssertFalse(lock.exists)
        app.terminate()
        app.launch()
        settings()
        for _ in 0..<5 {
            type("privacy-password", String(UUID().uuidString.prefix(8)))
            enter()
            XCTAssertTrue(app.buttons["privacy-enter"].wait(for: \.isEnabled, toEqual: false, timeout: 3))
        }
        let timer = app.staticTexts["privacy-countdown"]
        XCTAssertTrue(timer.waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        settings()
        XCTAssertTrue(timer.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["privacy-enter"].isEnabled)
        let cooldown = XCTAttachment(screenshot: app.screenshot())
        cooldown.name = "privacy-countdown"
        cooldown.lifetime = .keepAlways
        add(cooldown)
        let remove = app.buttons["privacy-delete"]
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        remove.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3))
        app.alerts.buttons["取消"].tap()
        XCTAssertTrue(remove.exists)
        remove.tap()
        app.alerts.buttons.matching(identifier: "privacy-delete-confirm").firstMatch.tap()
        XCTAssertTrue(app.alerts.buttons["好"].waitForExistence(timeout: 4))
        app.alerts.buttons["好"].tap()
        XCTAssertTrue(app.secureTextFields["privacy-confirm"].waitForExistence(timeout: 3))
        XCTAssertFalse(remove.exists)
#else
        throw XCTSkip("Requires an isolated simulator")
#endif
    }
}
