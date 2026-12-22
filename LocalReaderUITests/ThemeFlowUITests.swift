import XCTest

@MainActor
final class ThemeFlowUITests: XCTestCase {
    func testThemeSettingsOpensFromLibraryAndCreatesTheme() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-library"]
        app.launch()

        XCTAssertTrue(
            app.buttons["open-settings"].waitForExistence(timeout: 6),
            app.debugDescription
        )
        app.buttons["open-settings"].tap()
        XCTAssertTrue(app.buttons["settings-theme"].waitForExistence(timeout: 3))
        app.buttons["settings-theme"].tap()
        XCTAssertTrue(
            app.navigationBars["界面主题"].waitForExistence(timeout: 4),
            app.debugDescription
        )

        app.buttons["theme-create"].tap()
        XCTAssertTrue(
            app.textFields["theme-name"].waitForExistence(timeout: 3),
            app.debugDescription
        )
        app.textFields["theme-name"].tap()
        app.textFields["theme-name"].typeText("测试主题")
        app.buttons["theme-save"].tap()

        XCTAssertTrue(
            app.staticTexts["测试主题"].waitForExistence(timeout: 4),
            app.debugDescription
        )
    }

    func testSettingsRoutesToThemeSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-library"]
        app.launch()

        XCTAssertTrue(
            app.buttons["open-settings"].waitForExistence(timeout: 6),
            app.debugDescription
        )
        app.buttons["open-settings"].tap()
        XCTAssertTrue(
            app.buttons["settings-theme"].waitForExistence(timeout: 4),
            app.debugDescription
        )
        app.buttons["settings-theme"].tap()

        XCTAssertTrue(
            app.navigationBars["界面主题"].waitForExistence(timeout: 4),
            app.debugDescription
        )
        XCTAssertTrue(app.buttons["theme-restore-default"].exists)
    }
}
