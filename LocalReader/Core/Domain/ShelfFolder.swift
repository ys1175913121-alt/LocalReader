import Foundation

struct CategoryNameError: LocalizedError {
    var errorDescription: String? { L10n.text("请使用非空且不重复的分类名称。") }
}

struct ShelfFolder: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var sortOrder: Int
    let createdAt: Date

    init(id: UUID = UUID(), name: String, sortOrder: Int, createdAt: Date = .now) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}
