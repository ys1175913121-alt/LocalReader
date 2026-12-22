import Foundation

enum ReaderPageMode: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case single
    case double

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic:
            "自动"
        case .single:
            "单页"
        case .double:
            "双页"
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

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic:
            "自动"
        case .horizontal:
            "横向"
        case .vertical:
            "纵向"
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
        }
    }
}
