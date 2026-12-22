import Foundation

struct ManagedLibraryHierarchy: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let itemID: UUID
        let relativePath: String
        let isDirectory: Bool
    }

    struct Node: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        var itemIDs: [UUID]
        var children: [Node]
    }

    let root: Node

    init(entries: [Entry]) {
        var root = Node(id: "", name: L10n.text("本地阅读"), itemIDs: [], children: [])
        let comparator = NaturalPathSort()
        let sortedEntries = entries.sorted {
            comparator.compare($0.relativePath, $1.relativePath) == .orderedAscending
        }

        for entry in sortedEntries {
            let components = entry.relativePath
                .split(separator: "/", omittingEmptySubsequences: true)
                .map(String.init)
            guard !components.isEmpty else { continue }
            let folderComponents = entry.isDirectory
                ? components
                : Array(components.dropLast())
            Self.insert(
                itemID: entry.itemID,
                folderComponents: folderComponents,
                at: 0,
                parentPath: "",
                into: &root
            )
        }

        Self.sortChildren(in: &root, using: comparator)
        self.root = root
    }

    var folderPaths: [String] {
        Self.flattenedFolderPaths(in: root)
    }

    private static func insert(
        itemID: UUID,
        folderComponents: [String],
        at index: Int,
        parentPath: String,
        into node: inout Node
    ) {
        guard index < folderComponents.count else {
            node.itemIDs.append(itemID)
            return
        }

        let component = folderComponents[index]
        let path = parentPath.isEmpty ? component : "\(parentPath)/\(component)"
        let childIndex: Int
        if let existing = node.children.firstIndex(where: { $0.id == path }) {
            childIndex = existing
        } else {
            node.children.append(
                Node(id: path, name: component, itemIDs: [], children: [])
            )
            childIndex = node.children.index(before: node.children.endIndex)
        }

        insert(
            itemID: itemID,
            folderComponents: folderComponents,
            at: index + 1,
            parentPath: path,
            into: &node.children[childIndex]
        )
    }

    private static func sortChildren(
        in node: inout Node,
        using comparator: NaturalPathSort
    ) {
        node.children.sort {
            comparator.compare($0.name, $1.name) == .orderedAscending
        }
        for index in node.children.indices {
            sortChildren(in: &node.children[index], using: comparator)
        }
    }

    private static func flattenedFolderPaths(in node: Node) -> [String] {
        node.children.flatMap { child in
            [child.id] + flattenedFolderPaths(in: child)
        }
    }
}
