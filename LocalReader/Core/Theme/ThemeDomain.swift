import Foundation

enum ThemePageSlot: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case launch
    case library
    case settings

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .launch:
            return L10n.text("启动页")
        case .library:
            return L10n.text("书架")
        case .settings:
            return L10n.text("设置")
        }
    }
}

enum ThemeBackgroundKind: String, CaseIterable, Codable, Sendable {
    case solid
    case gradient
    case texture
    case image
    case licensedAsset
}

enum ThemeAssetSource: String, Codable, Sendable {
    case bundled
    case userImported
}

enum ThemeCropMode: String, CaseIterable, Codable, Sendable {
    case fill
    case fit
    case original
}

struct ThemePageConfiguration: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var backgroundKind: ThemeBackgroundKind
    var assetID: UUID?
    var cropMode: ThemeCropMode
    var overlayOpacity: Double
    var brightness: Double
    var blurRadius: Double
    var backgroundOpacity: Double
    var baseColorHex: String
    var accentColorHex: String
    var foregroundColorHex: String
    var cardOpacity: Double
    var usesMaterialCards: Bool

    init(
        isEnabled: Bool = false,
        backgroundKind: ThemeBackgroundKind = .solid,
        assetID: UUID? = nil,
        cropMode: ThemeCropMode = .fill,
        overlayOpacity: Double = 0,
        brightness: Double = 0,
        blurRadius: Double = 0,
        backgroundOpacity: Double = 1,
        baseColorHex: String = "#F2F2F7",
        accentColorHex: String = "#007AFF",
        foregroundColorHex: String = "#1C1C1E",
        cardOpacity: Double = 0.92,
        usesMaterialCards: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.backgroundKind = backgroundKind
        self.assetID = assetID
        self.cropMode = cropMode
        self.overlayOpacity = overlayOpacity
        self.brightness = brightness
        self.blurRadius = blurRadius
        self.backgroundOpacity = backgroundOpacity
        self.baseColorHex = baseColorHex
        self.accentColorHex = accentColorHex
        self.foregroundColorHex = foregroundColorHex
        self.cardOpacity = cardOpacity
        self.usesMaterialCards = usesMaterialCards
    }
}

struct ThemeAsset: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let fileName: String
    let thumbnailFileName: String
    let source: ThemeAssetSource
    let mimeType: String
    let pixelWidth: Int
    let pixelHeight: Int
    let byteCount: Int64
    let licenseText: String?
    let createdAt: Date
}

struct LocalTheme: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    let isBuiltIn: Bool
    var isActive: Bool
    var pages: [ThemePageSlot: ThemePageConfiguration]
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        isBuiltIn: Bool,
        isActive: Bool,
        pages: [ThemePageSlot: ThemePageConfiguration],
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isBuiltIn = isBuiltIn
        self.isActive = isActive
        self.pages = pages
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    static var defaultPages: [ThemePageSlot: ThemePageConfiguration] {
        Dictionary(
            uniqueKeysWithValues: ThemePageSlot.allCases.map { slot in
                (slot, ThemePageConfiguration())
            }
        )
    }

    static var defaultTheme: LocalTheme {
        LocalTheme(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "默认",
            isBuiltIn: true,
            isActive: true,
            pages: defaultPages,
            createdAt: Date(timeIntervalSinceReferenceDate: 0),
            updatedAt: Date(timeIntervalSinceReferenceDate: 0)
        )
    }
}

enum ThemeRepositoryError: Error, Equatable {
    case invalidRecord
    case cannotDeleteActiveTheme
    case themeNotFound
    case assetNotFound
}

protocol ThemeRepository: Sendable {
    func themes() async throws -> [LocalTheme]
    func theme(id: UUID) async throws -> LocalTheme?
    func activeTheme() async throws -> LocalTheme?
    func save(theme: LocalTheme) async throws
    func delete(themeID: UUID) async throws
    func setActive(themeID: UUID) async throws
    func update(
        page: ThemePageConfiguration,
        slot: ThemePageSlot,
        themeID: UUID
    ) async throws
    func save(asset: ThemeAsset) async throws
    func asset(id: UUID) async throws -> ThemeAsset?
    func assets() async throws -> [ThemeAsset]
    func delete(assetID: UUID) async throws
}
