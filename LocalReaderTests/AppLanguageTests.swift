import XCTest
@testable import LocalReader

final class AppLanguageTests: XCTestCase {
    func testReleaseResourcesAreInAppBundle() throws {
        XCTAssertEqual(AppMetadata.licenses.map(\.name), ["GRDB.swift", "ZIPFoundation", "PLzmaSDK", "UnRAR"])
        for license in AppMetadata.licenses {
            XCTAssertTrue(license.text.contains("Permission is hereby granted"))
        }
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try XCTUnwrap(plist as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        let apis = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let disk = apis.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryDiskSpace" }
        XCTAssertEqual(disk?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["E174.1"])
        let reasons = apis.flatMap { $0["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? [] }
        XCTAssertTrue(Set(["CA92.1", "C617.1", "3B52.1"]).isSubset(of: reasons))
    }

    func testSystemUsesFirstSupportedLanguageAndRespectsChineseScript() {
        for (tag, language) in [("zh-HK", AppLanguage.traditional), ("zh-TW", .traditional),
                                ("zh-Hans-HK", .simplified), ("zh-CN", .simplified), ("fr-CA", .french),
                                ("de-AT", .german), ("ja-JP", .japanese), ("es-MX", .spanish),
                                ("ko-KR", .korean), ("en-GB", .english)] {
            XCTAssertEqual(AppLanguage.system.resolved(preferences: ["nl-NL", tag, "ja"]), language, tag)
        }
        XCTAssertEqual(AppLanguage.system.resolved(preferences: ["nl-NL"]), .english)
        XCTAssertEqual(AppLanguage.french.resolved(preferences: ["zh-TW"]), .french)
    }

    func testEveryLanguageHasSameStringsAndFormatArguments() throws {
        func strings(_ language: AppLanguage) throws -> [String: String] {
            let folder = try XCTUnwrap(Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"))
            let data = try Data(contentsOf: folder.appendingPathComponent("Localizable.strings"))
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        }
        let reference = try strings(.simplified)
        XCTAssertNotNil(reference["书桌"])
        for language in AppLanguage.allCases where language != .system {
            let values = try strings(language)
            XCTAssertEqual(Set(values.keys), Set(reference.keys), language.rawValue)
            for (key, value) in values {
                XCTAssertFalse(value.isEmpty, key)
                XCTAssertEqual(key.components(separatedBy: "%@").count, value.components(separatedBy: "%@").count, key)
                XCTAssertFalse(value.replacingOccurrences(of: "%@", with: "").contains("%"), key)
            }
        }
    }
}
