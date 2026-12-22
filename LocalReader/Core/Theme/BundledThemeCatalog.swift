import Foundation

struct BundledThemeAsset: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let category: String
    let previewResourceName: String
    let imageResourceName: String
    let sourceText: String
    let licenseText: String

    var previewURL: URL? {
        Bundle.main.url(
            forResource: previewResourceName,
            withExtension: nil,
            subdirectory: "Themes"
        )
    }

    var imageURL: URL? {
        Bundle.main.url(
            forResource: imageResourceName,
            withExtension: nil,
            subdirectory: "Themes"
        )
    }
}

struct BundledThemeCatalog: Sendable {
    let entries: [BundledThemeAsset]

    init(entries: [BundledThemeAsset] = BundledThemeCatalog.defaultEntries) {
        self.entries = entries
    }

    func entry(id: String) -> BundledThemeAsset? {
        entries.first { $0.id == id }
    }

    func validatedEntries() -> [BundledThemeAsset] {
        entries.filter { entry in
            !entry.id.isEmpty &&
                !entry.name.isEmpty &&
                !entry.category.isEmpty &&
                !entry.previewResourceName.isEmpty &&
                !entry.imageResourceName.isEmpty &&
                !entry.sourceText.isEmpty &&
                !entry.licenseText.isEmpty
        }
    }

    // Image entries are added only after source and distribution rights are recorded.
    static let defaultEntries: [BundledThemeAsset] = []
}
