import XCTest

@MainActor
final class LanguageUITests: XCTestCase {
    func testOfflinePolicySupportAndLicenses() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-with-samples", "-reset-library", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.buttons["open-settings"].waitForExistence(timeout: 8))
        app.buttons["open-settings"].tap()
        for (id, heading, content) in [("policy", "隐私政策", "policy.overview"),
                                       ("support", "技术支持", "support.files"),
                                       ("licenses", "开源许可", "GRDB.swift")] {
            let row = app.buttons["settings-" + id]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            if !row.isHittable { app.swipeUp() }
            row.tap()
            XCTAssertTrue(app.staticTexts[content].waitForExistence(timeout: 4))
            app.navigationBars[heading].buttons.firstMatch.tap()
        }
#else
        throw XCTSkip("Use a fresh simulator for this fixture.")
#endif
    }

    func testLanguageChangesImmediatelyAndSurvivesRelaunch() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let flags = ["-ui-testing", "-with-samples", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchArguments = flags + ["-reset-library", "-reset-reader-settings"]
        app.launch()
        let settings = app.buttons["open-settings"]
        func capture(_ name: String) {
            let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            photo.name = name
            photo.lifetime = .keepAlways
            add(photo)
        }
        func openLanguages() {
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            settings.tap()
            let language = app.buttons["settings-language"]
            XCTAssertTrue(language.waitForExistence(timeout: 5))
            language.tap()
        }
        func choose(_ code: String, _ title: String) {
            let button = app.buttons["language-" + code]
            if !button.waitForExistence(timeout: 1) || !button.isHittable {
                if code == "system" { app.swipeDown() } else { app.swipeUp() }
            }
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 4))
            XCTAssertTrue(button.isSelected)
        }
        openLanguages()
        choose("zh-Hans", "语言")
        choose("es", "Idioma")
        choose("ko", "언어")
        choose("fr", "Langue")
        app.navigationBars["Langue"].buttons.firstMatch.tap()
        app.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Bureau"].waitForExistence(timeout: 5))
        capture("French desk")
        app.buttons["desk-all-files"].tap()
        XCTAssertTrue(app.buttons["filter-漫画"].waitForExistence(timeout: 6))
        capture("French library")
        app.buttons["return-home"].tap()
        XCTAssertTrue(app.buttons["desk-all-files"].waitForExistence(timeout: 5))
        openLanguages()
        choose("de", "Sprache")
        capture("Language list")
        app.navigationBars["Sprache"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Fertig"].waitForExistence(timeout: 5))
        capture("German settings")
        app.buttons["Fertig"].tap()
        XCTAssertTrue(app.staticTexts["Lesetisch"].waitForExistence(timeout: 5))
        app.buttons["desk-all-files"].tap()
        XCTAssertTrue(app.buttons["filter-漫画"].waitForExistence(timeout: 6))
        capture("German library")
        app.buttons["return-home"].tap()
        XCTAssertTrue(app.buttons["desk-all-files"].waitForExistence(timeout: 5))
        openLanguages()
        choose("ja", "言語")
        choose("zh-Hant", "語言")
        choose("en", "Language")
        app.navigationBars["Language"].buttons.firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Desk"].waitForExistence(timeout: 4))
        app.buttons["desk-read"].tap()
        let next = app.buttons["pdf-next-page"]
        XCTAssertTrue(next.waitForExistence(timeout: 6))
        next.tap()
        XCTAssertTrue(app.staticTexts["Page 2 of 5"].waitForExistence(timeout: 4))
        app.buttons["close-pdf-reader"].tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = flags
        app.launch()
        XCTAssertTrue(app.staticTexts["Desk"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["desk-read"].label.contains("Continue reading"))
        app.buttons["desk-all-files"].tap()
        XCTAssertTrue(app.buttons["filter-漫画"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["filter-漫画"].label, "Comics")
        XCTAssertTrue(app.buttons["月球旅店"].exists)
        app.buttons["return-home"].tap()
        XCTAssertTrue(app.buttons["desk-all-files"].waitForExistence(timeout: 5))
        openLanguages()
        choose("system", "语言")
#else
        throw XCTSkip("Fixture for simulator only")
#endif
    }
}
