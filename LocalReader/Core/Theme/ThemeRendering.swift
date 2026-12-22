import Foundation
import SwiftUI

struct ResolvedThemePage: Equatable, Sendable {
    let isEnabled: Bool
    let backgroundKind: ThemeBackgroundKind
    let imageURL: URL?
    let cropMode: ThemeCropMode
    let overlayOpacity: Double
    let brightness: Double
    let blurRadius: Double
    let backgroundOpacity: Double
    let baseColorHex: String
    let accentColorHex: String
    let foregroundColorHex: String
    let cardOpacity: Double
    let usesMaterialCards: Bool

    static let fallback = ResolvedThemePage(
        isEnabled: false,
        backgroundKind: .solid,
        imageURL: nil,
        cropMode: .fill,
        overlayOpacity: 0,
        brightness: 0,
        blurRadius: 0,
        backgroundOpacity: 1,
        baseColorHex: "#F2F2F7",
        accentColorHex: "#007AFF",
        foregroundColorHex: "#1C1C1E",
        cardOpacity: 0.92,
        usesMaterialCards: true
    )
}

protocol ThemeAssetURLProviding: Sendable {
    func imageURL(for asset: ThemeAsset) throws -> URL
}

extension ThemeAssetStore: ThemeAssetURLProviding {}

enum ThemeRendering {
    static func resolve(
        theme: LocalTheme?,
        slot: ThemePageSlot,
        overrides: [ThemePageSlot: ThemePageConfiguration],
        assets: [UUID: ThemeAsset],
        assetURLProvider: (any ThemeAssetURLProviding)?
    ) -> ResolvedThemePage {
        let page = overrides[slot]
            ?? theme?.pages[slot]
            ?? ThemePageConfiguration()

        let clamped = normalized(page)
        guard clamped.isEnabled else {
            return ResolvedThemePage(
                isEnabled: false,
                backgroundKind: .solid,
                imageURL: nil,
                cropMode: clamped.cropMode,
                overlayOpacity: clamped.overlayOpacity,
                brightness: clamped.brightness,
                blurRadius: clamped.blurRadius,
                backgroundOpacity: clamped.backgroundOpacity,
                baseColorHex: clamped.baseColorHex,
                accentColorHex: clamped.accentColorHex,
                foregroundColorHex: clamped.foregroundColorHex,
                cardOpacity: clamped.cardOpacity,
                usesMaterialCards: clamped.usesMaterialCards
            )
        }

        if clamped.backgroundKind == .image ||
            clamped.backgroundKind == .licensedAsset
        {
            guard let assetID = clamped.assetID,
                  let asset = assets[assetID],
                  let assetURLProvider,
                  let imageURL = try? assetURLProvider.imageURL(for: asset),
                  FileManager.default.fileExists(atPath: imageURL.path)
            else {
                return ResolvedThemePage(
                    isEnabled: true,
                    backgroundKind: .solid,
                    imageURL: nil,
                    cropMode: clamped.cropMode,
                    overlayOpacity: clamped.overlayOpacity,
                    brightness: clamped.brightness,
                    blurRadius: clamped.blurRadius,
                    backgroundOpacity: clamped.backgroundOpacity,
                    baseColorHex: clamped.baseColorHex,
                    accentColorHex: clamped.accentColorHex,
                    foregroundColorHex: clamped.foregroundColorHex,
                    cardOpacity: clamped.cardOpacity,
                    usesMaterialCards: clamped.usesMaterialCards
                )
            }
            return makeResolved(page: clamped, imageURL: imageURL)
        }

        return makeResolved(page: clamped, imageURL: nil)
    }

    private static func makeResolved(
        page: ThemePageConfiguration,
        imageURL: URL?
    ) -> ResolvedThemePage {
        ResolvedThemePage(
            isEnabled: page.isEnabled,
            backgroundKind: page.backgroundKind,
            imageURL: imageURL,
            cropMode: page.cropMode,
            overlayOpacity: page.overlayOpacity,
            brightness: page.brightness,
            blurRadius: page.blurRadius,
            backgroundOpacity: page.backgroundOpacity,
            baseColorHex: page.baseColorHex,
            accentColorHex: page.accentColorHex,
            foregroundColorHex: page.foregroundColorHex,
            cardOpacity: page.cardOpacity,
            usesMaterialCards: page.usesMaterialCards
        )
    }

    private static func normalized(
        _ page: ThemePageConfiguration
    ) -> ThemePageConfiguration {
        var page = page
        page.overlayOpacity = page.overlayOpacity.clamped(to: 0...1)
        page.brightness = page.brightness.clamped(to: -1...1)
        page.blurRadius = page.blurRadius.clamped(to: 0...24)
        page.backgroundOpacity = page.backgroundOpacity.clamped(to: 0...1)
        page.cardOpacity = page.cardOpacity.clamped(to: 0...1)
        return page
    }
}

struct ThemeRenderingContext: Equatable, Sendable {
    let activeThemeID: UUID
    let pages: [ThemePageSlot: ResolvedThemePage]

    init(
        activeThemeID: UUID = LocalTheme.defaultTheme.id,
        pages: [ThemePageSlot: ResolvedThemePage] = [:]
    ) {
        self.activeThemeID = activeThemeID
        self.pages = pages
    }

    func page(for slot: ThemePageSlot) -> ResolvedThemePage {
        pages[slot] ?? .fallback
    }

    static let fallback = ThemeRenderingContext(
        pages: Dictionary(
            uniqueKeysWithValues: ThemePageSlot.allCases.map {
                ($0, ResolvedThemePage.fallback)
            }
        )
    )
}

private struct ThemeRenderingEnvironmentKey: EnvironmentKey {
    static let defaultValue = ThemeRenderingContext.fallback
}

extension EnvironmentValues {
    var themeRendering: ThemeRenderingContext {
        get { self[ThemeRenderingEnvironmentKey.self] }
        set { self[ThemeRenderingEnvironmentKey.self] = newValue }
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
