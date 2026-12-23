import SwiftUI

/// The desk and files stay mounted. Only one presentation may own the window.
struct LibraryRouter {
    enum Sheet {
        case pick, folder, relocate, settings, ignored
        case review(LibraryReviewMode), editor(ShelfItem), rename(ShelfItem), move(ShelfItem)
        case category(CategoryDraft), details(OpenedFile)
    }
    enum Cover {
        case reader(ReaderSession), archive(SevenZipSelection)
    }
    struct Destination<Value>: Identifiable {
        let id = UUID()
        let value: Value
    }
    private enum Presentation {
        case sheet(Destination<Sheet>), cover(Destination<Cover>)
    }
    private var current: Presentation?
    var showDesk: Bool
    init(showDesk: Bool) { self.showDesk = showDesk }
    var idle: Bool { current == nil }
    var sheet: Destination<Sheet>? {
        get { if case .sheet(let value) = current { return value }; return nil }
        set {
            if let newValue { present(newValue.value) }
            else if case .sheet = current { current = nil }
        }
    }
    var cover: Destination<Cover>? {
        get { if case .cover(let value) = current { return value }; return nil }
        set {
            if let newValue { open(newValue.value) }
            else if case .cover = current { current = nil }
        }
    }
    mutating func present(_ sheet: Sheet) {
        if idle { current = .sheet(Destination(value: sheet)) }
    }
    mutating func open(_ cover: Cover) {
        if idle { current = .cover(Destination(value: cover)) }
    }
}
