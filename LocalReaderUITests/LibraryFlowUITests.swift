import XCTest
import UIKit

@MainActor
final class LibraryFlowUITests: XCTestCase {
    func testEmptyShelfOffersImportAndFolderGuidance() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-library"]
        app.launch()
        XCTAssertTrue(app.buttons["empty-open-file"].waitForExistence(timeout: 5))
        app.buttons["empty-open-folder"].tap()
        XCTAssertTrue(app.buttons["打开“文件”"].waitForExistence(timeout: 3))
    }

    func testImageReaderResumesAfterRelaunch() {
        assertResume(fixture: "-image-reader-fixture", title: "测试图片", prefix: "reader")
    }

    func testPDFReaderResumesAfterRelaunch() {
        assertResume(fixture: "-pdf-reader-fixture", title: "测试PDF", prefix: "pdf")
    }

    private func assertResume(fixture: String, title: String, prefix: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", fixture, "-multi-page", "-reset-reader-settings"]
        app.launch()
        let book = app.buttons[title]
        XCTAssertTrue(book.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["continue-reading"].exists)
        book.tap()
        let next = app.buttons["\(prefix)-next-page"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        let second = app.staticTexts["第 2 页，共 3 页"]
        XCTAssertTrue(second.waitForExistence(timeout: 3))
        app.buttons["关闭阅读器"].tap()
        let resume = app.buttons["continue-reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 4))
        app.terminate()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        next.tap()
        XCTAssertTrue(app.staticTexts["第 3 页，共 3 页"].waitForExistence(timeout: 3))
        app.buttons["关闭阅读器"].tap()
        XCTAssertTrue(book.waitForExistence(timeout: 4))
        XCTAssertFalse(resume.exists)
    }

    func testLayoutSwitchAndImmersivePageTurns() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-image-reader-fixture", "-reset-reader-settings"]
        app.launch()
        let layout = app.buttons["library-layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 6))
        let original = layout.label
        layout.tap()
        XCTAssertNotEqual(layout.label, original)
        layout.tap()
        app.buttons["测试图片"].tap()
        let reader = app.otherElements["image-page-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 5))
        reader.tap()
        reader.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        reader.tap()
        XCTAssertTrue(app.staticTexts["第 2 页，共 3 页"].waitForExistence(timeout: 3))
        app.buttons["reader-jump"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("3")
        app.alerts.buttons["跳转"].tap()
        XCTAssertTrue(app.staticTexts["第 3 页，共 3 页"].waitForExistence(timeout: 3))
    }

    func testResetLibraryRemovesManagedHierarchyFixture() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-managed-hierarchy-fixture",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["library-location-menu"].waitForExistence(timeout: 5))
        app.buttons["library-location-menu"].tap()
        XCTAssertTrue(
            app.buttons["managed-location-测试资料"].waitForExistence(timeout: 5),
            app.debugDescription
        )

        app.terminate()
        app.launchArguments = ["-ui-testing", "-reset-library"]
        app.launch()

        XCTAssertTrue(app.buttons["library-location-menu"].waitForExistence(timeout: 5))
        app.buttons["library-location-menu"].tap()
        XCTAssertFalse(
            app.buttons["managed-location-测试资料"].waitForExistence(timeout: 2),
            app.debugDescription
        )
    }

    func testManagedHierarchyAppearsInSidebarAndShowsRelativeLocation() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-managed-hierarchy-fixture",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["library-location-menu"].waitForExistence(timeout: 5))
        app.buttons["library-location-menu"].tap()
        let managedFolder = app.buttons["managed-location-测试资料"]
        XCTAssertTrue(managedFolder.waitForExistence(timeout: 3), app.debugDescription)
        managedFolder.tap()
        app.buttons["browse-测试资料/第 1 章"].tap()
        XCTAssertTrue(
            app.staticTexts["测试资料/第 1 章/示例.pdf"].waitForExistence(timeout: 5),
            app.debugDescription
        )
    }

    func testManagedFileActionsExposeRenameAndMoveToDiskCommands() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-managed-hierarchy-fixture",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["library-location-menu"].waitForExistence(timeout: 5))
        app.buttons["library-location-menu"].tap()
        let managedFolder = app.buttons["managed-location-测试资料"]
        XCTAssertTrue(managedFolder.waitForExistence(timeout: 3), app.debugDescription)
        managedFolder.tap()
        app.buttons["browse-测试资料/第 1 章"].tap()
        let item = app.buttons["示例"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.press(forDuration: 1)

        XCTAssertTrue(app.buttons["重命名文件"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["移动到本地文件夹"].exists)
        XCTAssertTrue(app.buttons["归入分类"].exists)
    }

    func testManagedParentFolderCanBeSelectedWhenSidebarIsVisible() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-managed-hierarchy-fixture",
        ]
        app.launch()

        let sidebarFolder = app.buttons["managed-folder-测试资料"]
        guard sidebarFolder.waitForExistence(timeout: 3) else {
            throw XCTSkip("Requires an iPad layout with the library sidebar visible.")
        }
        sidebarFolder.tap()
        app.buttons["browse-测试资料/第 1 章"].tap()

        XCTAssertTrue(
            app.staticTexts["测试资料/第 1 章/示例.pdf"].waitForExistence(timeout: 5),
            app.debugDescription
        )
    }

    func testLibraryShowsManagedFolderAndSecondaryImportActions() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-library"]
        app.launch()

        XCTAssertTrue(app.navigationBars["书架"].waitForExistence(timeout: 3))
        app.buttons["add-menu"].tap()
        XCTAssertTrue(app.buttons["menu-open-file"].exists)
        XCTAssertTrue(app.buttons["扫描“本地阅读”文件夹"].exists)
        XCTAssertTrue(app.buttons["menu-open-folder"].exists)
        XCTAssertTrue(app.buttons["新建分类"].exists)
    }

    func testExternalFolderSkipsGuidanceAfterPreviousSelection() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-hasCompletedImageFolderSelectionV2",
            "YES",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["library-location-menu"].waitForExistence(timeout: 5))
        app.buttons["add-menu"].tap()
        app.buttons["menu-open-folder"].tap()

        XCTAssertFalse(app.buttons["打开“文件”"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["打开"].waitForExistence(timeout: 5))
    }

    func testLibraryOffersBatchSelectionMode() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-image-reader-fixture", "-reset-reader-settings"]
        app.launch()

        XCTAssertTrue(app.buttons["library-location-menu"].waitForExistence(timeout: 5))
        let selectButton = app.buttons["select-library-items"]
        XCTAssertTrue(selectButton.waitForExistence(timeout: 2))

        selectButton.tap()

        XCTAssertTrue(app.buttons["select-all-library-items"].exists)
        XCTAssertTrue(app.buttons["finish-library-selection"].exists)
        XCTAssertFalse(app.buttons["batch-move-library-items"].exists)
        XCTAssertFalse(app.buttons["batch-remove-library-items"].exists)

        app.buttons["finish-library-selection"].tap()
        XCTAssertTrue(selectButton.waitForExistence(timeout: 2))
    }

    func testFolderPickerExposesCurrentFolderSelectionAction() throws {
        if UIDevice.current.userInterfaceIdiom == .pad {
            throw XCTSkip("iPad 文件选择器在未进入目录时显示禁用的系统按钮，需先选中目录")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-library", "-hasCompletedImageFolderSelectionV2", "NO"]
        app.launch()

        XCTAssertTrue(app.buttons["library-location-menu"].waitForExistence(timeout: 5))
        app.buttons["add-menu"].tap()
        app.buttons["menu-open-folder"].tap()
        let open = app.buttons["打开“文件”"]
        XCTAssertTrue(open.waitForExistence(timeout: 3))
        open.tap()

        XCTAssertTrue(
            app.buttons["打开"].waitForExistence(timeout: 5),
            app.debugDescription
        )
    }

    func testManagedItemCanBeHiddenAndRestoredWithoutDeletingItsSource() throws {
#if targetEnvironment(simulator)
        throw XCTSkip("Requires a preloaded physical-device fixture.")
#else
        let fixtureName = "LocalReader-图片目录"

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        let itemLabel = app.staticTexts[fixtureName]
        XCTAssertTrue(itemLabel.waitForExistence(timeout: 5))
        itemLabel.press(forDuration: 1)
        XCTAssertTrue(app.buttons["从书架移除"].waitForExistence(timeout: 2))
        app.buttons["从书架移除"].tap()
        XCTAssertTrue(app.buttons["从书架隐藏"].waitForExistence(timeout: 2))
        app.buttons["从书架隐藏"].tap()
        XCTAssertTrue(waitForDisappearance(itemLabel, timeout: 3))

        app.buttons["add-menu"].tap()
        app.buttons["sync-managed-library"].tap()
        XCTAssertFalse(itemLabel.waitForExistence(timeout: 2))
        app.buttons["library-location-menu"].tap()
        app.buttons["ignored-items"].tap()

        let restoreButton = app.buttons["恢复 \(fixtureName)"]
        XCTAssertTrue(restoreButton.waitForExistence(timeout: 3))
        restoreButton.tap()
        app.buttons["完成"].tap()
        XCTAssertTrue(itemLabel.waitForExistence(timeout: 5))
#endif
    }

    func testManagedImageDirectoryOpensAndPagesOnPhysicalDevice() throws {
#if targetEnvironment(simulator)
        throw XCTSkip("Requires a preloaded physical-device fixture.")
#else
        let fixtureName = "LocalReader-图片目录"

        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        app.launch()

        let item = app.buttons.matching(
            NSPredicate(
                format: "label == %@ AND identifier BEGINSWITH %@",
                fixtureName,
                "shelf-item-"
            )
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()

        let reader = app.otherElements["image-page-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["第 1 页，共 2 页"].waitForExistence(timeout: 3))

        reader.swipeLeft()
        XCTAssertTrue(app.staticTexts["第 2 页，共 2 页"].waitForExistence(timeout: 3))

        app.buttons["关闭阅读器"].tap()
        XCTAssertTrue(item.waitForExistence(timeout: 3))
#endif
    }

    func testImageReaderTogglesChromeAndScrubsPages() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-image-reader-fixture", "-reset-reader-settings"]
        app.launch()

        let item = app.buttons.matching(
            NSPredicate(
                format: "label == %@ AND identifier BEGINSWITH %@",
                "测试图片",
                "shelf-item-"
            )
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.tap()

        let reader = app.otherElements["image-page-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["第 1 页，共 3 页"].waitForExistence(timeout: 3))

        reader.tap()
        // A single tap is recognized only after the double-tap recognizer fails.
        XCTAssertTrue(app.sliders["reader-page-slider"].waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["reader-page-number"].waitForNonExistence(timeout: 2))

        reader.tap()
        let slider = app.sliders["reader-page-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 2))
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(app.staticTexts["第 3 页，共 3 页"].waitForExistence(timeout: 3))
    }

    func testImageReaderShowsNavigationAndPageModeControls() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-image-reader-fixture",
            "-reset-reader-settings",
        ]
        app.launch()

        let item = app.buttons.matching(
            NSPredicate(
                format: "label == %@ AND identifier BEGINSWITH %@",
                "测试图片",
                "shelf-item-"
            )
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.tap()

        XCTAssertTrue(app.buttons["reader-previous-page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reader-next-page"].exists)
        XCTAssertTrue(app.buttons["reader-page-mode-menu"].exists)
        XCTAssertTrue(app.buttons["reader-auto-page-toggle"].exists)

        app.buttons["reader-next-page"].tap()
        XCTAssertTrue(app.staticTexts["第 2 页，共 3 页"].waitForExistence(timeout: 3))

        app.buttons["reader-page-mode-menu"].tap()
        XCTAssertTrue(app.buttons["双页"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["双页"].tap()
    }

    func testImageReaderSupportsVerticalDirectionInPortrait() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-image-reader-fixture",
            "-reset-reader-settings",
        ]
        app.launch()

        let item = app.buttons.matching(
            NSPredicate(
                format: "label == %@ AND identifier BEGINSWITH %@",
                "测试图片",
                "shelf-item-"
            )
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.tap()

        let reader = app.otherElements["image-page-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["reader-scroll-direction-menu"].exists)

        app.buttons["reader-scroll-direction-menu"].tap()
        XCTAssertTrue(app.buttons["纵向"].waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["纵向"].tap()

        reader.swipeUp()
        XCTAssertTrue(app.staticTexts["第 2 页，共 3 页"].waitForExistence(timeout: 3))
    }

    func testImageReaderUsesTwoPagesInLandscapeOnIPad() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires an iPad device or simulator.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-image-reader-fixture", "-reset-reader-settings"]
        app.launch()

        let item = app.buttons.matching(
            NSPredicate(
                format: "label == %@ AND identifier BEGINSWITH %@",
                "测试图片",
                "shelf-item-"
            )
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)

        XCUIDevice.shared.orientation = .landscapeLeft
        guard waitForLandscape(app, timeout: 5) else {
            throw XCTSkip("The current simulator did not apply the landscape orientation.")
        }
        item.tap()

        let reader = app.otherElements["image-page-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["第 1 页，共 3 页"].waitForExistence(timeout: 3))

        reader.swipeLeft()
        XCTAssertTrue(app.staticTexts["第 3 页，共 3 页"].waitForExistence(timeout: 3))
    }

    func testPDFReaderShowsNativePageControls() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing",
            "-pdf-reader-fixture",
            "-reset-reader-settings",
        ]
        app.launch()

        let item = app.buttons.matching(
            NSPredicate(
                format: "label == %@ AND identifier BEGINSWITH %@",
                "测试PDF",
                "shelf-item-"
            )
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.tap()

        let reader = app.otherElements["pdf-page-reader"]
        XCTAssertTrue(reader.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.staticTexts["第 1 页，共 1 页"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["pdf-previous-page"].exists)
        XCTAssertTrue(app.buttons["pdf-next-page"].exists)
        XCTAssertTrue(app.sliders["pdf-page-slider"].exists)
    }

    private func waitForDisappearance(
        _ element: XCUIElement,
        timeout: TimeInterval
    ) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        return XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
            timeout: timeout
        ) == .completed
    }

    private func waitForLandscape(
        _ app: XCUIApplication,
        timeout: TimeInterval
    ) -> Bool {
        let window = app.windows.firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if window.exists, window.frame.width > window.frame.height {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        return false
    }
}

extension LibraryFlowUITests {
    func testDuplicateAndMissingReview() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let arguments = ["-ui-testing", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchArguments = arguments + ["-reset-library", "-duplicate-fixture"]
        app.launch()
        let notice = app.buttons["library-review-notice"]
        let check = app.buttons["library-check-duplicates"]
        let remove = app.buttons["review-remove"]
        XCTAssertTrue(notice.waitForExistence(timeout: 8))
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(remove.label, "移除所选记录（1）")
        let all = app.buttons["review-select-all"]
        XCTAssertEqual(all.label, "全选")
        all.tap()
        XCTAssertEqual(remove.label, "移除所选记录（3）")
        XCTAssertEqual(all.label, "取消全选")
        all.tap()
        XCTAssertFalse(remove.isEnabled)
        app.buttons["review-select-names"].tap()
        XCTAssertEqual(remove.label, "移除所选记录（2）")
        all.tap()
        XCTAssertEqual(remove.label, "移除所选记录（3）")
        remove.tap()
        app.buttons["移除记录"].tap()
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = arguments + ["-remove-review-fixture"]
        app.launch()
        XCTAssertTrue(notice.waitForExistence(timeout: 8), app.debugDescription)
        notice.tap()
        XCTAssertTrue(remove.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(remove.label, "移除所选记录（1）")
        XCTAssertTrue(app.buttons["重新定位"].exists)
        remove.tap()
        app.buttons["移除记录"].tap()
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()
        XCTAssertTrue(app.staticTexts["未发现重复或失效记录"].waitForExistence(timeout: 8), app.debugDescription)
        app.terminate()
        app.launchArguments = arguments + ["-reset-library"]
        app.launch()
#endif
    }

    func testCategoryCreationMembershipAndDeletion() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-with-samples", "-reset-library", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let books = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-item-'"))
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'category-book-'"))
        let add = app.buttons["category-add"]
        XCTAssertTrue(app.buttons["desk-add-menu"].waitForExistence(timeout: 8))
        app.buttons["desk-add-menu"].tap()
        app.buttons["menu-new-category"].tap()
        let name = app.textFields["category-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 4))
        name.tap()
        name.typeText("Weekend")
        app.buttons["category-save"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertEqual(books.count, 0)
        add.tap()
        XCTAssertTrue(choices["月球旅店"].waitForExistence(timeout: 4))
        choices["月球旅店"].tap()
        choices["夜航线"].tap()
        app.buttons["category-save"].tap()
        XCTAssertTrue(books["夜航线"].waitForExistence(timeout: 5))
        XCTAssertEqual(books.count, 2)
        books["夜航线"].press(forDuration: 1)
        app.buttons["移出分类"].tap()
        XCTAssertTrue(books["夜航线"].waitForNonExistence(timeout: 4))
        app.buttons["category-actions"].tap()
        app.buttons["删除分类"].tap()
        app.buttons["删除分类"].tap()
        XCTAssertTrue(books["夜航线"].waitForExistence(timeout: 5))
        XCTAssertEqual(books.count, 6)
        XCTAssertFalse(add.exists)
#else
        throw XCTSkip("Sample library requires an isolated simulator.")
#endif
    }

    func testDeskArrowKeys() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-with-samples", "-reset-library", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let cover = app.buttons["desk-cover-0"]
        XCTAssertTrue(cover.waitForExistence(timeout: 8))
        let first = cover.label
        let position = app.staticTexts["desk-position"]
        func checkPosition(_ index: Int) {
            let expected = NSPredicate(format: "label BEGINSWITH %@", String(index))
            let changed = XCTNSPredicateExpectation(predicate: expected, object: position)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 3), .completed)
        }
        checkPosition(1)
        app.typeKey(.leftArrow, modifierFlags: [])
        checkPosition(6)
        XCTAssertNotEqual(cover.label, first)
        app.typeKey(.rightArrow, modifierFlags: [])
        checkPosition(1)
        XCTAssertEqual(cover.label, first)
        app.buttons["desk-next"].tap()
        checkPosition(2)
        let second = cover.label
        app.buttons["desk-previous"].tap()
        checkPosition(1)
        app.typeKey(.rightArrow, modifierFlags: [])
        checkPosition(2)
        XCTAssertEqual(cover.label, second)
        app.buttons["desk-edit"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "book-title").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        app.typeKey(.leftArrow, modifierFlags: [])
        app.buttons["取消"].tap()
        checkPosition(2)
        app.typeKey(.leftArrow, modifierFlags: [])
        checkPosition(1)
    }

    func testArrowKeysFollowVisibleScreen() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-with-samples", "-reset-library", "-reset-reader-settings",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let cover = app.buttons["desk-cover-0"]
        XCTAssertTrue(cover.waitForExistence(timeout: 8))
        let first = cover.label
        app.buttons["desk-all-files"].tap()
        let search = app.textFields["shelf-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        search.typeText("ac")
        app.typeKey(.leftArrow, modifierFlags: [])
        search.typeText("b")
        XCTAssertEqual(search.value as? String, "abc")
        app.buttons["取消"].tap()
        app.typeKey(.rightArrow, modifierFlags: [])
        app.buttons["return-home"].tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 4))
        XCTAssertEqual(cover.label, first)
        app.buttons["desk-read"].tap()
        XCTAssertTrue(app.buttons["pdf-next-page"].waitForExistence(timeout: 5))
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["第 2 页，共 5 页"].waitForExistence(timeout: 4))
        app.buttons["关闭阅读器"].tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 4))
        XCTAssertEqual(cover.label, first)
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertNotEqual(cover.label, first)
    }

    func testDeskSwitchAndRecentPDF() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        let books = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-item-'"))
        app.launchArguments = ["-ui-testing", "-image-reader-fixture", "-pdf-reader-fixture", "-multi-page", "-reset-reader-settings"]
        app.launch()
        continueAfterFailure = false
        for (title, next) in [("测试图片", "reader-next-page"), ("测试PDF", "pdf-next-page")] {
            XCTAssertTrue(books[title].waitForExistence(timeout: 8))
            books[title].tap()
            XCTAssertTrue(app.buttons[next].waitForExistence(timeout: 6))
            app.buttons[next].tap()
            XCTAssertTrue(app.staticTexts["第 2 页，共 3 页"].waitForExistence(timeout: 4))
            app.buttons["关闭阅读器"].tap()
        }
        app.buttons["open-desk"].tap()
        let cover = app.buttons["desk-cover-0"]
        XCTAssertTrue(cover.waitForExistence(timeout: 4))
        XCTAssertTrue(cover.label.contains("测试PDF"))
        cover.swipeLeft()
        XCTAssertTrue(cover.label.contains("测试图片"))
        app.buttons["desk-ribbon-1"].tap()
        XCTAssertTrue(app.buttons["pdf-next-page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["第 2 页，共 3 页"].exists)
        app.buttons["关闭阅读器"].tap()
        app.buttons["desk-recent"].tap()
        XCTAssertTrue(books["测试图片"].exists)
        XCTAssertTrue(books["测试PDF"].exists)
    }

    func testShelfAliasSearchAndSortAcrossLaunches() {
        let app = XCUIApplication()
        let books = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-item-'"))
        app.launchArguments = ["-ui-testing", "-pdf-reader-fixture", "-image-reader-fixture"]
        app.launch()
        continueAfterFailure = false
        XCTAssertTrue(books["测试PDF"].waitForExistence(timeout: 8))
        app.buttons["filter-PDF"].tap()
        XCTAssertFalse(books["测试图片"].exists)
        books["测试PDF"].press(forDuration: 1)
        app.buttons["编辑书籍"].tap()
        let name = app.descendants(matching: .any).matching(identifier: "book-title").firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Metro")
        app.buttons["保存"].tap()
        app.buttons["shelf-sort"].tap()
        app.buttons["最早导入"].tap()
        app.terminate()
        app.launchArguments = ["-ui-testing"]
        app.launch()
        let sort = app.buttons["shelf-sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 6))
        XCTAssertTrue(sort.label.contains("最早导入"))
        let search = app.textFields["shelf-search"]
        search.tap()
        search.typeText("metro")
        XCTAssertFalse(books["测试图片"].exists)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'metro'")).firstMatch.exists)
        app.buttons["清空搜索"].tap()
        search.typeText("pdf")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'metro'")).firstMatch.exists)
        app.buttons["取消"].tap()
        sort.tap()
        app.buttons["最近导入"].tap()
    }
}

extension LibraryFlowUITests {
    func testWelcomeShelfAdaptsAndOpensHelp() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-library", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let covers = app.buttons["welcome-covers"]
        let file = app.buttons["empty-open-file"]
        let folder = app.buttons["empty-open-folder"]
        XCTAssertTrue(file.waitForExistence(timeout: 8))
        if pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(waitForLandscape(app, timeout: 6))
            // During rotation the window becomes wide before the controls finish moving.
            let landscape = NSPredicate { _, _ in
                MainActor.assumeIsolated {
                    covers.frame.maxX < file.frame.minX && abs(app.windows.firstMatch.frame.minX) < 1
                }
            }
            let settled = XCTNSPredicateExpectation(predicate: landscape, object: app)
            XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 5), .completed)
            XCTAssertLessThan(covers.frame.maxX, file.frame.minX)
        }
        XCTAssertTrue(folder.isHittable)
        XCTAssertTrue(app.navigationBars["书架"].exists)
        let initial = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        initial.name = "welcome"
        initial.lifetime = .keepAlways
        add(initial)
        covers.swipeLeft()
        XCTAssertEqual(covers.value as? String, "夜航线")
        if pad {
            XCUIDevice.shared.orientation = .portrait
        }
        app.buttons["empty-help"].tap()
        XCTAssertTrue(app.navigationBars["导入图书"].waitForExistence(timeout: 4))
        app.buttons["完成"].tap()
        XCTAssertTrue(file.waitForExistence(timeout: 4))
        let vertical = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        vertical.name = "vertical"
        vertical.lifetime = .keepAlways
        add(vertical)
        folder.tap()
        XCTAssertTrue(app.buttons["打开“文件”"].waitForExistence(timeout: 4))
#else
        throw XCTSkip("The empty shelf uses a dedicated simulator.")
#endif
    }
}

extension LibraryFlowUITests {
    func testHomeAndSamples() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let flags = ["-ui-testing", "-with-samples", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchArguments = flags + ["-reset-library", "-reset-reader-settings"]
        app.launch()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let down = app.buttons["desk-all-files"]
        let cover = app.buttons["desk-cover-0"]
        let books = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-item-'"))
        func capture(_ name: String) {
            let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            photo.name = name
            photo.lifetime = .keepAlways
            add(photo)
        }
        XCTAssertTrue(down.waitForExistence(timeout: 8))
        if pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(waitForLandscape(app, timeout: 6))
            // The window reports its final size before the rotation animation finishes.
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        }
        XCTAssertTrue(cover.label.contains("月球旅店"))
        XCTAssertTrue(down.isHittable)
        capture("home")
        down.tap()
        XCTAssertTrue(books["月球旅店"].waitForExistence(timeout: 6))
        XCTAssertEqual(books.count, 6)
        capture("allbooks")
        app.swipeUp()
        XCTAssertTrue(down.waitForExistence(timeout: 4))
        cover.swipeLeft()
        XCTAssertTrue(cover.label.contains("群山来信"))
        cover.swipeRight()
        app.buttons["desk-read"].tap()
        let next = app.buttons["pdf-next-page"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(app.staticTexts[pad ? "第 3 页，共 5 页" : "第 2 页，共 5 页"].waitForExistence(timeout: 4))
        if pad {
            let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.tap()
            XCTAssertTrue(next.waitForNonExistence(timeout: 4))
            capture("reading")
            center.tap()
            XCTAssertTrue(next.waitForExistence(timeout: 4))
        } else {
            capture("reading")
        }
        app.buttons["关闭阅读器"].tap()
        XCTAssertTrue(down.waitForExistence(timeout: 4))
        app.terminate()
        app.launchArguments = flags
        app.launch()
        XCTAssertTrue(down.waitForExistence(timeout: 8))
        capture("resume")
        app.buttons["desk-read"].tap()
        XCTAssertTrue(app.staticTexts[pad ? "第 3 页，共 5 页" : "第 2 页，共 5 页"].waitForExistence(timeout: 4))
        app.buttons["关闭阅读器"].tap()
        XCTAssertTrue(down.waitForExistence(timeout: 4))
        cover.swipeDown()
        XCTAssertTrue(books["夜航线"].waitForExistence(timeout: 5))
        books["夜航线"].tap()
        let manga = app.buttons["reader-next-page"]
        XCTAssertTrue(manga.waitForExistence(timeout: 5))
        manga.tap()
        XCTAssertTrue(app.staticTexts[pad && app.frame.width > app.frame.height ? "第 3 页，共 4 页" : "第 2 页，共 4 页"].waitForExistence(timeout: 4))
        capture("manga")
        if pad {
            let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.tap()
            XCTAssertTrue(manga.waitForNonExistence(timeout: 4))
            capture("spread")
            center.tap()
            XCTAssertTrue(manga.waitForExistence(timeout: 4))
        }
        app.buttons["关闭阅读器"].tap()
        app.buttons["return-home"].tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 4))
        XCTAssertTrue(cover.label.contains("夜航线"))
        XCUIDevice.shared.orientation = .portrait
        capture("verticalhome")
#else
        throw XCTSkip("Fixture for simulator only")
#endif
    }
}

extension LibraryFlowUITests {
    func testNestedComicsAndLongShelfSwipe() throws {
#if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-with-samples", "-image-reader-fixture", "-nested-images",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let down = app.buttons["desk-all-files"]
        XCTAssertTrue(down.waitForExistence(timeout: 8))
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(waitForLandscape(app, timeout: 5))
        }
        down.tap()
        let total = app.staticTexts["shelf-count"]
        XCTAssertTrue(total.waitForExistence(timeout: 7))
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '423'"), object: total)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 15), .completed)
        app.buttons["return-home"].tap()
        XCTAssertTrue(down.waitForExistence(timeout: 4))
        app.swipeDown()
        XCTAssertTrue(total.waitForExistence(timeout: 4))
        XCTAssertTrue(total.label.contains("423"))
        XCTAssertFalse(app.buttons["browse-测试图片"].exists)
        app.buttons["library-location-menu"].tap()
        app.buttons["managed-location-测试图片"].tap()
        let second = app.buttons["browse-测试图片/作品2"]
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        let tenth = app.buttons["browse-测试图片/作品10"]
        XCTAssertTrue(second.frame.minX < tenth.frame.minX || second.frame.minY < tenth.frame.minY)
        let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        photo.name = "folders"
        photo.lifetime = .keepAlways
        add(photo)
        let toggle = app.buttons["toggle-subfolders"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        toggle.tap()
        XCTAssertTrue(total.waitForExistence(timeout: 4))
        XCTAssertTrue(total.label.contains("417"))
        XCTAssertFalse(second.exists)
        toggle.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        second.tap()
        let books = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-item-'"))
        XCTAssertTrue(books["第1话"].waitForExistence(timeout: 4))
        XCTAssertTrue((books["第1话"].value as? String)?.contains("2 页") == true)
        app.swipeUp()
        // The desk now stays mounted offscreen. Verify the active page and
        // tappable controls, not just membership in the accessibility tree.
        XCTAssertTrue(app.buttons["return-home"].isHittable)
        XCTAssertFalse(down.isHittable)
        for _ in 0..<14 {
            if down.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(down.isHittable)
        down.tap()
        XCTAssertTrue(total.waitForExistence(timeout: 4))
        XCTAssertTrue(total.label.contains("423"))
#else
        throw XCTSkip("Fixture for simulator only")
#endif
    }
}

extension LibraryFlowUITests {
    func testWidePDFAndMangaDirection() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires iPad") }
        continueAfterFailure = false
        let app = XCUIApplication()
        func capture(_ name: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        app.launchArguments = ["-ui-testing", "-reset-library", "-reset-reader-settings", "-with-samples"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(waitForLandscape(app, timeout: 8))
        let down = app.buttons["desk-all-files"]
        XCTAssertTrue(down.waitForExistence(timeout: 12))
        app.buttons["desk-read"].tap()
        let next = app.buttons["pdf-next-page"]
        XCTAssertTrue(next.waitForExistence(timeout: 9))
        next.tap()
        XCTAssertTrue(app.staticTexts["第 3 页，共 5 页"].waitForExistence(timeout: 6))
        capture("pdfspread")
        next.tap()
        XCTAssertTrue(app.staticTexts["第 5 页，共 5 页"].waitForExistence(timeout: 5))
        XCTAssertFalse(next.isEnabled)
        app.buttons["pdf-previous-page"].tap()
        app.buttons["reader-page-mode-menu"].tap()
        app.buttons["单页"].tap()
        next.tap()
        XCTAssertTrue(app.staticTexts["第 4 页，共 5 页"].waitForExistence(timeout: 5))
        app.buttons["close-pdf-reader"].tap()
        XCTAssertTrue(down.waitForExistence(timeout: 5))
        down.tap()
        let book = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'shelf-item-' AND label == %@", "夜航线")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 6))
        book.tap()
        let menu = app.buttons["reader-scroll-direction-menu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        app.buttons["从右向左"].tap()
        let reader = app.otherElements["image-page-reader"]
        let right = reader.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.48))
        right.doubleTap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(app.staticTexts["第 1 页，共 4 页"].exists)
        right.doubleTap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        reader.swipeRight()
        XCTAssertTrue(app.staticTexts["第 3 页，共 4 页"].waitForExistence(timeout: 6))
        reader.swipeLeft()
        XCTAssertTrue(app.staticTexts["第 1 页，共 4 页"].waitForExistence(timeout: 6))
        menu.tap()
        XCTAssertTrue(app.buttons["从右向左"].waitForExistence(timeout: 5))
        capture("mangartl")
    }
}

extension LibraryFlowUITests {
    func testNightDeskAndFiles() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-with-samples", "-reset-library",
                               "-paper.appearance", "night", "-interface.language", "zh-Hans"]
        app.launch()
        func capture(_ name: String) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.55))
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let down = app.buttons["desk-all-files"]
        XCTAssertTrue(down.waitForExistence(timeout: 12))
        capture("nightdesk")
        down.tap()
        XCTAssertTrue(app.buttons["return-home"].waitForExistence(timeout: 6))
        capture("nightfiles")
        app.buttons["return-home"].tap()
        XCTAssertTrue(app.buttons["open-settings"].waitForExistence(timeout: 6))
        app.buttons["open-settings"].tap()
        let mode = app.buttons["paper-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 6))
        mode.tap()
        XCTAssertTrue(app.buttons["夜间"].waitForExistence(timeout: 5))
        capture("modes")
        app.buttons["纸色"].tap()
        app.buttons["完成"].tap()
        XCTAssertTrue(down.waitForExistence(timeout: 6))
        #else
        throw XCTSkip("Requires an isolated simulator")
        #endif
    }
}
