import SwiftUI
import UniformTypeIdentifiers

extension LibraryView {
    var fileBrowser: some View {
        Group {
            if widthClass == .regular && !store.items.isEmpty {
                NavigationSplitView {
                    LibrarySidebar(
                        selection: sidebarSelection,
                        folders: store.folders,
                        counts: store.categoryCounts, newCategory: { router.present(.category(CategoryDraft())) },
                        editCategory: { router.present(.category(CategoryDraft(folder: $0))) },
                        deleteCategory: { deletingCategory = $0 },
                        managedHierarchy: store.browseHierarchy
                    )
                    .scrollContentBackground(.hidden)
                    .background { WelcomePaper().ignoresSafeArea() }

                    .tint(WelcomePaper.ink)
                } detail: {
                    libraryContent
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                libraryContent
            }
        }
    }

    var libraryContent: some View {
        NavigationStack {
            ZStack {
                WelcomePaper().ignoresSafeArea()
                if libraryPage.isEnabled {
                    ThemePreviewView(page: libraryPage, showsSampleContent: false)
                        .ignoresSafeArea()
                        .opacity(isWelcome ? 0.14 : 1)
                        .accessibilityHidden(true)
                }
                shelf.foregroundStyle(libraryPage.isEnabled && !isWelcome
                    ? Color(hex: libraryPage.foregroundColorHex) : WelcomePaper.ink)
            }
            .navigationTitle(isWelcome ? L10n.text("书架") : selectedLocationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { libraryToolbar }
        }
    }

    @ViewBuilder var shelf: some View {
        if isWelcome {
            if store.isSynchronizing {
                ProgressView("正在整理书架")
            } else {
                EmptyShelfView(openFile: { router.present(.pick) }, openFolder: chooseFolder)
            }
        } else {
            GeometryReader { viewport in
                let height = viewport.size.height
                let listing = store.listing
                let location = store.selectedManagedPath
                ScrollView {
                    if !isSelectionMode {
                        searchBar
                        if !searching { categoryBar }
                        filters
                    }
                    VStack(spacing: 10) {
                        if !isSelectionMode {
                            directoryLinks(listing)
                        }
                        if !listing.books.isEmpty || listing.folders.isEmpty || isSelectionMode {
                            FileGrid(
                                items: isSelectionMode ? store.visibleItems : listing.books,
                                folders: store.folders,
                                managedPathsByItemID: store.managedPathsByItemID,
                                coverLoader: shelfCoverLoader,
                                title: selectedLocationTitle,
                                searchText: store.searchText,
                                onReset: {
                                    store.searchText = ""
                                    selectScope(.all)
                                },
                                isSelectionMode: $isSelectionMode,
                                selectedItemIDs: $selectedItemIDs,
                                onOpen: startReader,
                                onRelocate: relocate,
                                onEdit: { router.present(.editor($0)) },
                                isRecent: isRecent,
                                sort: store.selectedManagedPath == nil ? $store.sort : $store.directorySort,
                                onRename: { router.present(.rename($0)) },
                                onMoveManagedFile: { router.present(.move($0)) },
                                onNewCategory: { router.present(.category(CategoryDraft(preselected: [$0.id]))) },
                                onMove: { item, id in categorize([item.id], id) },
                                onRemove: { pendingRemoval = $0 }
                            )
                        }
                    }
                    .onGeometryChange(for: Bool.self) { geometry in
                        geometry.frame(in: .named("fileBrowser")).maxY <= height + 2
                    } action: { atBottom in
                        guard location == store.selectedManagedPath else { return }
                        bottomLocation = location
                        filesAtBottom = atBottom
                    }
                }
                .coordinateSpace(name: "fileBrowser")
                .id(sidebarSelection.wrappedValue)
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .contentMargins(.vertical, 12, for: .scrollContent)
                .refreshable { await store.checkOnOpen() }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isSelectionMode, !searching, let book = store.continueReading {
                        ResumeDock(book: book, loader: shelfCoverLoader,
                                   resume: { startReader(item: book) }, showDesk: returnHome)
                    }
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
    }

    @ViewBuilder
    func directoryLinks(_ listing: LibraryStore.DirectoryListing) -> some View {
        if let path = store.selectedManagedPath {
            HStack {
                Button {
                    let parent = (path as NSString).deletingLastPathComponent
                    if parent.isEmpty { enterFiles(.all) } else { store.selectedManagedPath = parent }
                } label: {
                    Label("上一级", systemImage: "chevron.left").frame(minHeight: 44)
                }.accessibilityIdentifier("parent-folder")
                Spacer()
                if !listing.folders.isEmpty {
                    Button {
                        store.includeSubfolders.toggle()
                    } label: {
                        if store.includeSubfolders {
                            Label("按目录浏览", systemImage: "folder")
                        } else {
                            Label("查看全部书籍", systemImage: "square.grid.2x2")
                        }
                    }.frame(minHeight: 44).accessibilityIdentifier("toggle-subfolders")
                }
            }
        }
        if !store.includeSubfolders && !listing.folders.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 12)], spacing: 10) {
                ForEach(listing.folders) { folder in
                    Button { store.selectedManagedPath = folder.id } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "folder.fill").font(.title2).foregroundStyle(libraryTint)
                            Text(folder.name).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Text(L10n.text("%@ 本", String(folder.count))).foregroundStyle(.secondary).font(.caption)
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .padding(.horizontal, 15).frame(minHeight: 62)
                        .background(libraryTint.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain).accessibilityIdentifier("browse-" + folder.id)
                }
            }.padding(.vertical, 6)
        }
    }

    var isRecent: Bool { store.selectedScope == .recent && store.selectedManagedPath == nil }

    func startReview(_ mode: LibraryReviewMode) {
        if mode == .duplicates { store.hasNameMatches = false }
        store.missingCount = 0
        store.uncertainCount = 0
        router.present(.review(mode))
    }

    @ViewBuilder var reviewNotice: some View {
        let lost = store.missingCount > 0 || store.uncertainCount > 0
        if lost || store.hasNameMatches {
            HStack {
                Button { startReview(lost ? .missing : .duplicates) } label: {
                    if lost {
                        Label(store.missingCount > 0
                            ? L10n.text("找不到 %@ 份原文件，查看记录", String(store.missingCount))
                            : L10n.text("部分文件暂时无法验证，查看记录"), systemImage: "exclamationmark.triangle")
                    } else {
                        Label("发现同名文件，查看并清理", systemImage: "doc.on.doc")
                    }
                }
                .accessibilityIdentifier("library-review-notice")
                Spacer()
                Button {
                    if lost { store.missingCount = 0; store.uncertainCount = 0 }
                    else { store.hasNameMatches = false }
                } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel("关闭")
            }.padding(.horizontal).font(.subheadline).background(.regularMaterial)
        }
    }

    var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索书名、备注或文件夹", text: $store.searchText)
                    .focused($searching).submitLabel(.search)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .accessibilityIdentifier("shelf-search")
                    .onSubmit { searching = false }
                if !store.searchText.isEmpty {
                    Button { store.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 13)
            .frame(minHeight: 42)
            .background(libraryTint.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
            if searching {
                Button("取消") { store.searchText = ""; searching = false }
            } else if store.selectedScope == .all && store.selectedManagedPath == nil {
                Button("查重", systemImage: "doc.on.doc") { startReview(.duplicates) }
                    .fixedSize().frame(minHeight: 44).accessibilityIdentifier("library-check-duplicates")
            } else if store.selectedScope == .unavailable {
                Button("检查", systemImage: "arrow.clockwise") { startReview(.missing) }.fixedSize()
            }
        }
        .padding(.bottom, 3)
    }

    @ViewBuilder var categoryBar: some View {
        if let folder = store.currentCategory {
            HStack {
                Label(folder.name, systemImage: "tag.fill")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("添加书籍", systemImage: "plus") { router.present(.category(CategoryDraft(folder: folder))) }
                    .buttonStyle(.bordered).accessibilityIdentifier("category-add")
                Menu {
                    Button("管理分类", systemImage: "pencil") { router.present(.category(CategoryDraft(folder: folder))) }
                    Button("删除分类", systemImage: "trash", role: .destructive) { deletingCategory = folder }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("管理分类").accessibilityIdentifier("category-actions")
            }.padding(.vertical, 4)
        } else if widthClass == .compact && store.selectedManagedPath == nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button("新建分类", systemImage: "plus") { router.present(.category(CategoryDraft())) }
                        .accessibilityIdentifier("category-new")
                    ForEach(store.folders) { folder in
                        Button(folder.name, systemImage: "tag") { enterFiles(.folder(folder.id)) }
                    }
                }
                .font(.subheadline)
                .buttonStyle(.bordered)
                .padding(.vertical, 5)
            }
        }
    }

    var filters: some View {
        HStack(spacing: 0) {
            ForEach(ShelfFilter.allCases, id: \.self) { option in
                let active = !isRecent && store.filter == option
                Button {
                    if isRecent { selectScope(.all) }
                    store.filter = option
                } label: {
                    Text(option.displayTitle)
                        .font(.subheadline.bold())
                        .foregroundStyle(active ? libraryTint : Color.primary.opacity(0.65))
                        .frame(minHeight: 44).padding(.horizontal, 10)
                        .overlay(alignment: .bottom) {
                            if active { Capsule().fill(libraryTint).frame(height: 3) }
                        }
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("filter-" + option.rawValue)
            }
            Spacer()
            Button { selectScope(isRecent ? .all : .recent) } label: {
                Label("最近阅读", systemImage: "clock")
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    .foregroundStyle(isRecent ? libraryTint : Color.primary.opacity(0.78))
            }
            .accessibilityIdentifier("recent-books")
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .overlay(alignment: .bottom) { Divider() }
    }
}
