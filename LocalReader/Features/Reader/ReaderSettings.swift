import Foundation

enum ReaderPageMode: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case single
    case double

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic:
            L10n.text("自动")
        case .single:
            L10n.text("单页")
        case .double:
            L10n.text("双页")
        }
    }

    var symbolName: String {
        switch self {
        case .automatic:
            "wand.and.stars"
        case .single:
            "rectangle.portrait"
        case .double:
            "rectangle.split.2x1"
        }
    }
}

enum ReaderScrollDirection: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case horizontal
    case vertical
    case rightToLeft

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic:
            L10n.text("自动")
        case .horizontal:
            L10n.text("横向")
        case .vertical:
            L10n.text("纵向")
        case .rightToLeft:
            L10n.text("从右向左")
        }
    }

    var symbolName: String {
        switch self {
        case .automatic:
            "wand.and.stars"
        case .horizontal:
            "arrow.left.and.right"
        case .vertical:
            "arrow.up.and.down"
        case .rightToLeft:
            "arrow.left"
        }
    }
}
