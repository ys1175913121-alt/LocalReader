import SwiftUI

struct FileGrid: View {
    let items: [ShelfItem]
    let folders: [ShelfFolder]
    let title: String
    let searchText: String
    let onReset: () -> Void
    @AppStorage("library.listLayout") private var listLayout = false
    @Environment(\.dynamicTypeSize) private var textSize
    let managedPathsByItemID: [UUID: String]
    let coverLoader: any ShelfCoverLoading
    @Binding var isSelectionMode: Bool
    @Binding var selectedItemIDs: Set<UUID>
    let onOpen: (ShelfItem) -> Void
    let onRelocate: (ShelfItem) -> Void
    let onEdit: (ShelfItem) -> Void
    let isRecent: Bool
    @Binding var sort: ShelfSort
    let onRename: (ShelfItem) -> Void
    let onMoveManagedFile: (ShelfItem) -> Void
    let onMove: (ShelfItem, UUID?) -> Void
    let onRemove: (ShelfItem) -> Void

    init(
        items: [ShelfItem],
        folders: [ShelfFolder],
        managedPathsByItemID: [UUID: String] = [:],
        coverLoader: any ShelfCoverLoading,
        title: String = "全部文件",
        searchText: String = "",
        onReset: @escaping () -> Void = {},
        isSelectionMode: Binding<Bool> = .constant(false),
        selectedItemIDs: Binding<Set<UUID>> = .constant([]),
        onOpen: @escaping (ShelfItem) -> Void,
        onRelocate: @escaping (ShelfItem) -> Void,
        onEdit: @escaping (ShelfItem) -> Void = { _ in },
        isRecent: Bool = false,
        sort: Binding<ShelfSort> = .constant(.newest),
        onRename: @escaping (ShelfItem) -> Void,
        onMoveManagedFile: @escaping (ShelfItem) -> Void = { _ in },
        onMove: @escaping (ShelfItem, UUID?) -> Void,
        onRemove: @escaping (ShelfItem) -> Void
    ) {
        self.items = items
        self.title = title
        self.searchText = searchText
        self.onReset = onReset
        self.folders = folders
        self.managedPathsByItemID = managedPathsByItemID
        self.coverLoader = coverLoader
        _isSelectionMode = isSelectionMode
        _selectedItemIDs = selectedItemIDs
        self.onOpen = onOpen
        self.onRelocate = onRelocate
        self.onEdit = onEdit
        self.isRecent = isRecent
        _sort = sort
        self.onRename = onRename
        self.onMoveManagedFile = onMoveManagedFile
        self.onMove = onMove
        self.onRemove = onRemove
    }

    private var useRows: Bool { listLayout || textSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(searchText.isEmpty ? title : "搜索结果")
                    .font(.title3.bold())
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(items.count) 本")
                    .accessibilityIdentifier("shelf-count")
                    .font(.subheadline.monospacedDigit())
                    .opacity(0.74)
                Spacer()
                if !isRecent && !items.isEmpty {
                    Menu {
                        Picker("排序方式", selection: $sort) {
                            ForEach(ShelfSort.allCases) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                    } label: {
                        Label(sort.rawValue, systemImage: "arrow.up.arrow.down")
                            .font(.subheadline)
                            .frame(minHeight: 44)
                    }
                    .accessibilityLabel("排序方式，" + sort.rawValue)
                    .accessibilityIdentifier("shelf-sort")
                }
                if !textSize.isAccessibilitySize && !items.isEmpty {
                    Button {
                        listLayout.toggle()
                    } label: {
                        Image(systemName: listLayout ? "square.grid.2x2" : "list.bullet")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("library-layout")
                    .accessibilityLabel(listLayout ? "切换到封面" : "切换到列表")
                }
            }
            if items.isEmpty {
                ContentUnavailableView {
                    if searchText.isEmpty {
                        Label("这里还没有书", systemImage: "books.vertical")
                    } else {
                        Label("没有匹配的书", systemImage: "magnifyingglass")
                    }
                } description: {
                    if !searchText.isEmpty { Text("试试其他书名或文件夹名称。") }
                } actions: {
                    Button("查看全部文件", action: onReset)
                }
                .padding(.top, 48)
            } else {
                let columns = useRows
                    ? [GridItem(.flexible())]
                    : [GridItem(.adaptive(minimum: 96, maximum: 166), spacing: 14, alignment: .top)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: useRows ? 14 : 17) {
                    ForEach(items) { item in
                        shelfEntry(item)
                    }
                }
            }
        }
        .padding(.bottom, 24)
    }

    private func shelfEntry(_ item: ShelfItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                Self.dispatchTap(
                    item, isSelectionMode: isSelectionMode,
                    selectedItemIDs: &selectedItemIDs, onOpen: onOpen
                )
            } label: {
                let layout = useRows
                    ? AnyLayout(HStackLayout(spacing: 16))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
                layout {
                    ShelfCoverView(item: item, loader: coverLoader)
                        .aspectRatio(0.735, contentMode: .fit)
                        .frame(width: useRows ? 60 : nil)
                        .overlay(alignment: .topTrailing) {
                            if isSelectionMode {
                                Image(systemName: selectedItemIDs.contains(item.id)
                                      ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(.white)
                                    .background(.black.opacity(0.5), in: Circle())
                                    .padding(6)
                            }
                        }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.displayName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                            .truncationMode(.middle)
                        if item.status == .unavailable {
                            Label("重新定位", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            Text(metadata(item))
                                .font(.caption.monospacedDigit())
                                .opacity(0.74)
                            if let summary = item.countSummary {
                                Text(summary).font(.caption.monospacedDigit()).opacity(0.74)
                            }
                            if isRecent, let date = item.lastOpenedAt {
                                Text(date.readingTime).font(.caption).opacity(0.74)
                            }
                            if let progress = item.readingProgress, !progress.isFinished {
                                ProgressView(value: progress.fraction)
                                    .frame(maxWidth: 140)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shelf-item-\(item.id.uuidString)")
            .accessibilityLabel(item.displayName)
            .accessibilityValue(isSelectionMode
                ? (selectedItemIDs.contains(item.id) ? "已选择" : "未选择")
                : (item.status == .unavailable ? "需要重新定位" : metadata(item)))
            .modifier(FileActions(
                item: item, folders: folders, managedRelativePath: managedPathsByItemID[item.id],
                onRelocate: { onRelocate(item) }, onEdit: { onEdit(item) }, onRename: { onRename(item) },
                onMoveManagedFile: { onMoveManagedFile(item) }, onMove: { onMove(item, $0) },
                onRemove: { onRemove(item) }
            ))
            if let path = managedPathsByItemID[item.id] ?? item.directoryPath, path.contains("/") {
                Text(path)
                    .font(.caption2)
                    .opacity(0.74)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.leading, useRows ? 76 : 0)
                    .accessibilityIdentifier("managed-path-\(item.id.uuidString)")
            }
        }
    }

    private func metadata(_ item: ShelfItem) -> String {
        let format = ShelfCoverPlaceholder.presentation(sourceKind: item.sourceKind, format: item.format).formatLabel
        if let progress = item.readingProgress {
            if progress.isFinished { return "已读完　\(progress.pageCount) 页" }
            return "\(format)  \(progress.pageIndex + 1)/\(progress.pageCount) 页"
        }
        let prefix = item.sample == nil ? format : "样书 · " + format
        if let total = item.totalPages { return "\(prefix)  \(total) 页" }
        return prefix
    }

    static func dispatchOpen(
        _ item: ShelfItem,
        onOpen: (ShelfItem) -> Void
    ) {
        onOpen(item)
    }

    static func dispatchTap(
        _ item: ShelfItem,
        isSelectionMode: Bool,
        selectedItemIDs: inout Set<UUID>,
        onOpen: (ShelfItem) -> Void
    ) {
        guard isSelectionMode else {
            onOpen(item)
            return
        }

        if selectedItemIDs.contains(item.id) {
            selectedItemIDs.remove(item.id)
        } else {
            selectedItemIDs.insert(item.id)
        }
    }
}
