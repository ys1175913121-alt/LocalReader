import Foundation

enum AppMetadata {
    static let displayName = "本地阅读"
    static let contact = "1175913121@qq.com"
    static var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(release) (\(build))"
    }

    static let licenses: [(name: String, text: String)] = ["GRDB.swift", "ZIPFoundation", "PLzmaSDK", "UnRAR"].compactMap { name in
        guard let url = Bundle.main.url(forResource: name + "-LICENSE", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return (name, text)
    }
}
