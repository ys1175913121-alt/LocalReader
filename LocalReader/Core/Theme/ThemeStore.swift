import Foundation
import Observation

enum ThemeStoreError: Error, Equatable {
    case invalidName
    case themeNotFound
    case cannotRenameBuiltIn
    case cannotEditBuiltIn
    case cannotDeleteActiveTheme
    case cannotDeleteBuiltIn
}

@MainActor
@Observable
final class ThemeStore {
    private let repository: any ThemeRepository
    private let assetStore: ThemeAssetStore?
    private let assetURLProvider: (any ThemeAssetURLProviding)?

    private(set) var themes: [LocalTheme] = []
    private(set) var activeTheme: LocalTheme = .defaultTheme
    private(set) var assets: [UUID: ThemeAsset] = [:]
    private(set) var isLoading = false
    var lastError: String?

    private var previewOverrides: [PreviewKey: ThemePageConfiguration] = [:]
    private var previewGeneration: UInt64 = 0

    init(
        repository: any ThemeRepository,
        assetStore: ThemeAssetStore? = nil
    ) {
        self.repository = repository
        self.assetStore = assetStore
        self.assetURLProvider = assetStore
    }

    func load() async throws {
        guard !isLoading else { return }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        do {
            var loadedThemes = try await repository.themes()
            let loadedAssets = try await repository.assets()
            if loadedThemes.isEmpty {
                try await repository.save(theme: .defaultTheme)
                loadedThemes = try await repository.themes()
            }

            if let persistedActive = loadedThemes.first(where: \.isActive) {
                activeTheme = persistedActive
            } else {
                try await repository.save(theme: .defaultTheme)
                loadedThemes = try await repository.themes()
                activeTheme = loadedThemes.first(where: \.isActive)
                    ?? .defaultTheme
            }
            themes = loadedThemes.sorted(by: Self.themeSort)
            assets = Dictionary(uniqueKeysWithValues: loadedAssets.map {
                ($0.id, $0)
            })
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    @discardableResult
    func create(
        name: String,
        pages: [ThemePageSlot: ThemePageConfiguration] = LocalTheme.defaultPages
    ) async throws -> LocalTheme {
        let name = try Self.validatedName(name)
        let theme = LocalTheme(
            name: name,
            isBuiltIn: false,
            isActive: false,
            pages: pages
        )
        try await repository.save(theme: theme)
        try await load()
        return theme
    }

    @discardableResult
    func copy(themeID: UUID, name: String? = nil) async throws -> LocalTheme {
        guard let source = try await repository.theme(id: themeID) else {
            throw ThemeStoreError.themeNotFound
        }
        let copyName = try Self.validatedName(
            name ?? L10n.text("%@ 副本", source.isBuiltIn ? L10n.text("默认") : source.name)
        )
        let copy = LocalTheme(
            name: copyName,
            isBuiltIn: false,
            isActive: false,
            pages: source.pages
        )
        try await repository.save(theme: copy)
        try await load()
        return copy
    }

    func rename(themeID: UUID, to name: String) async throws {
        guard let theme = try await repository.theme(id: themeID) else {
            throw ThemeStoreError.themeNotFound
        }
        guard !theme.isBuiltIn else {
            throw ThemeStoreError.cannotRenameBuiltIn
        }
        let name = try Self.validatedName(name)
        var renamed = theme
        renamed.name = name
        renamed.updatedAt = .now
        try await repository.save(theme: renamed)
        try await load()
    }

    func apply(themeID: UUID) async throws {
        try await repository.setActive(themeID: themeID)
        try await load()
    }

    func delete(themeID: UUID) async throws {
        guard let theme = try await repository.theme(id: themeID) else {
            throw ThemeStoreError.themeNotFound
        }
        guard !theme.isActive else {
            throw ThemeStoreError.cannotDeleteActiveTheme
        }
        guard !theme.isBuiltIn else {
            throw ThemeStoreError.cannotDeleteBuiltIn
        }
        try await repository.delete(themeID: themeID)
        try await cleanupOrphanedAssets()
        try await load()
    }

    func update(
        page: ThemePageConfiguration,
        slot: ThemePageSlot,
        themeID: UUID
    ) async throws {
        guard let theme = try await repository.theme(id: themeID) else {
            throw ThemeStoreError.themeNotFound
        }
        guard !theme.isBuiltIn else {
            throw ThemeStoreError.cannotEditBuiltIn
        }
        try await repository.update(page: page, slot: slot, themeID: themeID)
        previewOverrides.removeValue(forKey: PreviewKey(themeID: themeID, slot: slot))
        try await load()
    }

    func save(asset: ThemeAsset) async throws {
        try await repository.save(asset: asset)
        assets[asset.id] = asset
    }

    func delete(assetID: UUID) async throws {
        let asset = try await repository.asset(id: assetID)
        try await repository.delete(assetID: assetID)
        if let asset {
            try? assetStore?.delete(asset)
        }
        assets.removeValue(forKey: assetID)
    }

    /// Removes database records and derivative files no longer referenced by a theme.
    func cleanupOrphanedAssets() async throws {
        let loadedThemes = try await repository.themes()
        let referencedAssetIDs = Set(
            loadedThemes.flatMap { theme in
                theme.pages.values.compactMap(\.assetID)
            }
        )
        let loadedAssets = try await repository.assets()
        for asset in loadedAssets where !referencedAssetIDs.contains(asset.id) {
            try await repository.delete(assetID: asset.id)
            try? assetStore?.delete(asset)
            assets.removeValue(forKey: asset.id)
        }
    }

    func beginPreview(
        themeID: UUID,
        slot: ThemePageSlot,
        page: ThemePageConfiguration
    ) -> UInt64 {
        previewGeneration &+= 1
        previewOverrides[PreviewKey(themeID: themeID, slot: slot)] = page
        return previewGeneration
    }

    @discardableResult
    func cancelPreview(token: UInt64) -> Bool {
        guard token == previewGeneration else { return false }
        previewOverrides.removeAll()
        previewGeneration &+= 1
        return true
    }

    func resolvedPage(
        for theme: LocalTheme? = nil,
        slot: ThemePageSlot
    ) -> ResolvedThemePage {
        let theme = theme ?? activeTheme
        let override = previewOverrides[PreviewKey(themeID: theme.id, slot: slot)]
        return ThemeRendering.resolve(
            theme: theme,
            slot: slot,
            overrides: override.map { [slot: $0] } ?? [:],
            assets: assets,
            assetURLProvider: assetURLProvider
        )
    }

    var renderingContext: ThemeRenderingContext {
        ThemeRenderingContext(
            activeThemeID: activeTheme.id,
            pages: Dictionary(
                uniqueKeysWithValues: ThemePageSlot.allCases.map {
                    ($0, resolvedPage(slot: $0))
                }
            )
        )
    }

    private static func validatedName(_ rawName: String) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else {
            throw ThemeStoreError.invalidName
        }
        return name
    }

    private static func themeSort(_ lhs: LocalTheme, _ rhs: LocalTheme) -> Bool {
        if lhs.isBuiltIn != rhs.isBuiltIn {
            return lhs.isBuiltIn
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt < rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private struct PreviewKey: Hashable {
        let themeID: UUID
        let slot: ThemePageSlot
    }
}
