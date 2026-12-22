import XCTest

@MainActor
final class ThemeFlowUITests: XCTestCase {
    private func openThemes() throws -> XCUIApplication {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-library", "-with-samples",
                               "-interface.language", "zh-Hans", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        XCTAssertTrue(app.buttons["open-settings"].waitForExistence(timeout: 10))
        app.buttons["open-settings"].tap()
        XCTAssertTrue(app.buttons["settings-theme"].waitForExistence(timeout: 4))
        app.buttons["settings-theme"].tap()
        XCTAssertTrue(app.navigationBars["界面主题"].waitForExistence(timeout: 5))
        return app
#else
        throw XCTSkip("Theme fixtures require a simulator")
#endif
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testSettingsRoutesToThemeSettings() throws {
        let app = try openThemes()
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "默认")).count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "theme-create").count, 1)
        XCTAssertFalse(app.buttons["theme-restore-default"].exists)
        capture("theme-default")
    }

    func testThemeSettingsOpensFromLibraryAndCreatesTheme() throws {
        let app = try openThemes()
        app.buttons["theme-create"].tap()
        let field = app.textFields["theme-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("测试主题")
        app.buttons["theme-save"].tap()
        let actions = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'theme-actions-'"))
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 6))
        capture("theme-custom")
        actions.firstMatch.tap()
        app.buttons["应用"].tap()
        let restore = app.buttons["theme-restore-default"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        XCTAssertEqual(actions.count, 1)
        XCTAssertTrue(app.buttons["测试主题"].exists)
        capture("theme-active")
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["默认"].exists)
    }
}
