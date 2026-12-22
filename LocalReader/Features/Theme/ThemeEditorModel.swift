import Foundation
import Observation

enum ThemeEditorError: Error, Equatable {
    case missingAssetStore
    case invalidName
}

@MainActor
@Observable
final class ThemeEditorModel {
    private let store: ThemeStore
    private let assetStore: ThemeAssetStore?
    private let originalTheme: LocalTheme?
    private let isNewTheme: Bool
    private var pendingAssets: [UUID: ThemeStoredAsset] = [:]

    private(set) var draft: LocalTheme
    private(set) var selectedSlot: ThemePageSlot = .library

    var name: String {
        get { draft.name }
        set { draft.name = newValue }
    }

    var hasChanges: Bool {
        guard let originalTheme else {
            return true
        }
        return draft != originalTheme || !pendingAssets.isEmpty
    }

    var currentPage: ThemePageConfiguration {
        draft.pages[selectedSlot] ?? ThemePageConfiguration()
    }

    var previewPage: ResolvedThemePage {
        var assets = store.assets
        for pending in pendingAssets.values {
            assets[pending.asset.id] = pending.asset
        }
        return ThemeRendering.resolve(
            theme: draft,
            slot: selectedSlot,
            overrides: [selectedSlot: currentPage],
            assets: assets,
            assetURLProvider: assetStore
        )
    }

    init(
        store: ThemeStore,
        theme: LocalTheme? = nil,
        assetStore: ThemeAssetStore? = nil
    ) {
        self.store = store
        self.assetStore = assetStore
        self.originalTheme = theme
        self.isNewTheme = theme == nil
        self.draft = theme ?? LocalTheme(
            name: "",
            isBuiltIn: false,
            isActive: false,
            pages: LocalTheme.defaultPages
        )
    }

    func select(slot: ThemePageSlot) {
        selectedSlot = slot
    }

    func updateCurrentPage(
        _ update: (inout ThemePageConfiguration) -> Void
    ) {
        var page = draft.pages[selectedSlot] ?? ThemePageConfiguration()
        update(&page)
        draft.pages[selectedSlot] = page
    }

    @discardableResult
    func importAsset(from sourceURL: URL) throws -> ThemeAsset {
        guard let assetStore else {
            throw ThemeEditorError.missingAssetStore
        }
        let stored = try assetStore.importAsset(from: sourceURL)
        pendingAssets[stored.asset.id] = stored
        updateCurrentPage { page in
            page.isEnabled = true
            page.backgroundKind = .image
            page.assetID = stored.asset.id
        }
        return stored.asset
    }

    @discardableResult
    func save() async throws -> LocalTheme {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.count <= 80 else {
            throw ThemeEditorError.invalidName
        }
        draft.name = trimmedName

        let referencedAssetIDs = Set(
            draft.pages.values.compactMap(\.assetID)
        )
        let unusedPendingAssets = pendingAssets.values.filter {
            !referencedAssetIDs.contains($0.asset.id)
        }
        for stored in unusedPendingAssets {
            try? assetStore?.delete(stored.asset)
            pendingAssets.removeValue(forKey: stored.asset.id)
        }

        for stored in pendingAssets.values where referencedAssetIDs.contains(stored.asset.id) {
            try await store.save(asset: stored.asset)
        }

        let savedTheme: LocalTheme
        if isNewTheme {
            savedTheme = try await store.create(
                name: draft.name,
                pages: draft.pages
            )
        } else {
            if let originalTheme,
               draft.name != originalTheme.name
            {
                try await store.rename(themeID: draft.id, to: draft.name)
            }
            let originalPages = originalTheme?.pages ?? [:]
            for slot in ThemePageSlot.allCases {
                let newPage = draft.pages[slot] ?? ThemePageConfiguration()
                let oldPage = originalPages[slot] ?? ThemePageConfiguration()
                guard newPage != oldPage else { continue }
                try await store.update(
                    page: newPage,
                    slot: slot,
                    themeID: draft.id
                )
            }
            try await store.load()
            savedTheme = store.themes.first(where: { $0.id == draft.id })
                ?? draft
        }

        try await store.cleanupOrphanedAssets()
        try await store.load()
        let refreshedTheme = store.themes.first(where: { $0.id == draft.id })
            ?? savedTheme
        pendingAssets.removeAll()
        draft = refreshedTheme
        return refreshedTheme
    }

    func cancel() {
        for stored in pendingAssets.values {
            try? assetStore?.delete(stored.asset)
        }
        pendingAssets.removeAll()
        if let originalTheme {
            draft = originalTheme
        } else {
            draft = LocalTheme(
                name: L10n.text("新主题"),
                isBuiltIn: false,
                isActive: false,
                pages: LocalTheme.defaultPages
            )
        }
        selectedSlot = .library
    }
}
