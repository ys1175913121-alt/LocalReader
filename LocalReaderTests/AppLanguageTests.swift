import XCTest
@testable import LocalReader

final class AppLanguageTests: XCTestCase {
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
