import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case simplified = "zh-Hans"
    case traditional = "zh-Hant"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case spanish = "es"
    case french = "fr"
    case german = "de"

    var id: String { rawValue }

    // Keep each name readable even when the current language is unfamiliar.
    var title: String {
        switch self {
        case .system: L10n.text("跟随系统")
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .english: "English"
        case .japanese: "日本語"
        case .korean: "한국어"
        case .spanish: "Español"
        case .french: "Français"
        case .german: "Deutsch"
        }
    }

    func resolved(preferences: [String]) -> Self {
        guard self == .system else { return self }
        for identifier in preferences {
            let language = Locale.Language(identifier: identifier)
            if language.languageCode?.identifier == "zh" {
                return language.script?.identifier == "Hant" ? .traditional : .simplified
            }
            if let code = language.languageCode?.identifier, let match = Self(rawValue: code), match != .system {
                return match
            }
        }
        return .english
    }
}

// Both SwiftUI and off-main import errors read this preference. No global
// AppleLanguages override, so changes never reset system pickers or the library.
@Observable final class LanguageSettings: Sendable {
    static let shared = LanguageSettings()
    private static let key = "interface.language"

    var selection: AppLanguage {
        get {
            access(keyPath: \.selection)
            return UserDefaults.standard.string(forKey: Self.key).flatMap(AppLanguage.init) ?? .system
        }
        set {
            withMutation(keyPath: \.selection) {
                UserDefaults.standard.set(newValue.rawValue, forKey: Self.key)
            }
        }
    }
}

enum L10n {
    static var language: AppLanguage {
        let selection = LanguageSettings.shared.selection
        guard selection == .system else { return selection }
        return selection.resolved(preferences: Locale.preferredLanguages)
    }

    static var locale: Locale { Locale(identifier: language.rawValue) }

    static func text(_ key: String, _ arguments: String...) -> String {
        let format = bundles[language]?.localizedString(forKey: key, value: key, table: nil) ?? key
        return arguments.isEmpty ? format : String(format: format, arguments: arguments)
    }

    private static let bundles: [AppLanguage: Bundle] = {
        var result: [AppLanguage: Bundle] = [:]
        for language in AppLanguage.allCases where language != .system {
            if let url = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj") {
                result[language] = Bundle(url: url)
            }
        }
        return result
    }()
}
