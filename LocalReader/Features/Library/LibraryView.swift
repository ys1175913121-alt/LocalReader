import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(PrivacyController.self) private var privacy
    @Environment(\.readerWindowID) private var readerWindow
    @Environment(\.isPrivateLibrary) private var isPrivate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasCompletedImageFolderSelectionV2")
    private var hasCompletedImageFolderSelection = false
    @Bindable var store: LibraryStore
    let sampleRepository: GRDBShelfRepository?
    let importer: FileImportService
    let directoryImporter: DirectoryImportService
    let relocation: RelocationService
    let readerPreparation: ReaderPreparationService
    let imagePageLoader: any ImagePageLoading
    let shelfCoverLoader: any ShelfCoverLoading
    let themeStore: ThemeStore?
    let themeAssetStore: ThemeAssetStore?

    @State private var sevenZip: SevenZipSelection?
    @State private var showPicker = false
    @State private var showFolderPicker = false
    @State private var showFolderPickerGuidance = false
    @State private var importTask: Task<Void, Never>?
    @State private var importWarning: String?
    @State private var review: LibraryReviewMode?
    @State private var reviewRelocation: ShelfItem?
    @State private var relocatingItem: ShelfItem?
    @State private var showRelocationPicker = false
    @State private var renamingItem: ShelfItem?
    @State private var editingItem: ShelfItem?
    @State private var showDesk = false
    @State private var deskSelection: UUID?
    @State private var ready = false
    @State private var bottomLocation: String?
    @State private var filesAtBottom = false
    @FocusState private var searching: Bool
    @AppStorage("library.sort") private var savedSort = ShelfSort.newest
    @State private var movingManagedItem: ShelfItem?
    @State private var categoryDraft: CategoryDraft?
    @State private var deletingCategory: ShelfFolder?
    @State private var categoryNotice: String?
    @State private var pendingSelection = ImportSelection()
    @State private var showOpenMode = false
    @State private var temporaryFile: OpenedFile?
    @State private var pendingRemoval: ShelfItem?
    @State private var showIgnoredItems = false
    @State private var readerSession: ReaderSession?
    @State private var readerPreparationTask: Task<Void, Never>?
    @State private var readerPreparationRequestID: UUID?
    @State private var isPreparingReader = false
    @State private var isSelectionMode = false
    @State private var selectedItemIDs: Set<UUID> = []
    @State private var showBatchRemovalConfirmation = false
    @State private var showSettings = false
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.colorScheme) private var colorScheme

    init(
        store: LibraryStore,
        sampleRepository: GRDBShelfRepository? = nil,
        importer: FileImportService,
        directoryImporter: DirectoryImportService,
        relocation: RelocationService,
        readerPreparation: ReaderPreparationService,
        imagePageLoader: any ImagePageLoading,
        shelfCoverLoader: any ShelfCoverLoading,
        themeStore: ThemeStore? = nil,
        themeAssetStore: ThemeAssetStore? = nil
    ) {
        self.store = store
        self.sampleRepository = sampleRepository
        _showDesk = State(initialValue: sampleRepository != nil)
        self.importer = importer
        self.directoryImporter = directoryImporter
        self.relocation = relocation
        self.readerPreparation = readerPreparation
        self.imagePageLoader = imagePageLoader
        self.shelfCoverLoader = shelfCoverLoader
        self.themeStore = themeStore
        self.themeAssetStore = themeAssetStore
    }

    private var libraryPage: ResolvedThemePage {
        themeStore?.resolvedPage(slot: .library) ?? .fallback
    }

    private var isWelcome: Bool {
        store.items.isEmpty && store.selectedScope == .all && store.searchText.isEmpty
    }

    private var libraryTint: Color {
        if !isWelcome && libraryPage.isEnabled { return Color(hex: libraryPage.accentColorHex) }
        return WelcomePaper.ink
    }

    private func allowed(_ urls: [URL]) -> Bool {
        guard isPrivate else { return true }
        do {
            for url in urls { try PrivateVault.validateSource(url, publicRoot: privacy.publicRoot) }
            return true
        } catch {
            store.report(error)
            return false
        }
    }

    private func picked(_ urls: [URL], foldersOnly: Bool = false) {
        let selection = ImportSelection(urls, foldersOnly: foldersOnly)
        guard allowed(selection.files + selection.folders) else { return }
        let sets = SevenZipSource.groups(selection.files)
        if !sets.isEmpty {
            let others = ImportSelection(selection.folders + selection.files.filter { SevenZipSource.partBase($0) == nil })
            let hasOthers = !others.folders.isEmpty || !others.files.isEmpty
            presentArchive(SevenZipSelection(sets: sets, otherFiles: hasOthers ? others : nil))
        } else if selection.files.isEmpty, selection.folders.count == 1, let folder = selection.folders.first {
            Task {
                let scan = await Task.detached { SevenZipSource.scan(folder) }.value
                if scan.sets.isEmpty { startImport(selection) }
                else { presentArchive(SevenZipSelection(sets: scan.sets, otherFiles: scan.mixed ? selection : nil)) }
            }
        } else if !selection.files.isEmpty {
            pendingSelection = selection
            showOpenMode = true
        } else if !selection.folders.isEmpty {
            startImport(selection)
        }
    }

    // Catalyst can finish its document-picker sheet before calling didPick.
    // Use the picker result directly and let the system panel finish closing.
    private func presentArchive(_ input: SevenZipSelection) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, sevenZip == nil else { return }
            sevenZip = input
        }
    }

    private var pickerPages: some View {
        Group {
            if showDesk && !ready {
                WelcomePaper().ignoresSafeArea().overlay { ProgressView("正在整理书架") }
            } else {
                ShelfPager(showDesk: showDesk, canReturn: canSwipeHome,
                           openFiles: { enterFiles(.all) }, openDesk: returnHome) {
                    if hasBooks {
                        desk.tint(WelcomePaper.ink).environment(\.colorScheme, .light)
                    }
                } files: {
                    fileBrowser.tint(libraryTint)
                        .environment(\.colorScheme, libraryPage.isEnabled && !isWelcome ? colorScheme : .light)
                }
            }
        }
        .tint(showDesk ? WelcomePaper.ink : libraryTint)
        .preferredColorScheme(libraryPage.isEnabled && !showDesk && !isWelcome ? nil : .light)
        .sheet(item: $review, onDismiss: {
            if let item = reviewRelocation {
                reviewRelocation = nil
                relocate(item)
            }
        }) { mode in
            LibraryReview(store: store, mode: mode) { reviewRelocation = $0 }
        }
        .sheet(item: $editingItem) { book in
            BookEditor(item: book, loader: shelfCoverLoader, store: store)
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(
                contentTypes: [.data, .folder],
                allowsMultipleSelection: true,
                onPick: { urls in
                    showPicker = false
                    picked(urls)
                },
                onCancel: {
                    showPicker = false
                }
            )
        }
        .sheet(isPresented: $showFolderPicker) {
            DocumentPicker(
                contentTypes: [.folder],
                allowsMultipleSelection: false,
                onPick: { urls in
                    showFolderPicker = false
                    picked(urls, foldersOnly: true)
                },
                onCancel: {
                    showFolderPicker = false
                }
            )
        }
        .confirmationDialog(
            L10n.text("导入文件夹（含子文件夹）"),
            isPresented: $showFolderPickerGuidance,
            titleVisibility: .visible
        ) {
            Button("打开“文件”") {
                showFolderPickerGuidance = false
                Task { @MainActor in
                    await Task.yield()
                    showFolderPicker = true
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("进入父文件夹，点一次右上角“打开”即可。所有子文件夹会自动导入，原目录保留。每个文件夹的图片单独成册，PDF、电子书和漫画压缩包各自成书。")
        }
        .sheet(isPresented: $showRelocationPicker) {
            DocumentPicker(
                contentTypes: relocatingItem?.sourceKind == .imageDirectory ? [.folder] : [.item],
                allowsMultipleSelection: false,
                onPick: { urls in
                    showRelocationPicker = false
                    guard let item = relocatingItem, let url = urls.first, allowed([url]) else {
                        relocatingItem = nil
                        return
                    }
                    relocatingItem = nil
                    perform {
                        if item.sourceKind == .imageDirectory {
                            _ = try await directoryImporter.rebindDirectory(item: item, to: url)
                        } else {
                            _ = try await relocation.rebind(item: item, to: url)
                        }
                        try await store.refreshAfterRelocation()
                        await store.checkOnOpen()
                    }
                },
                onCancel: {
                    showRelocationPicker = false
                    relocatingItem = nil
                }
            )
        }
        .confirmationDialog("如何打开所选文件？", isPresented: $showOpenMode) {
            if pendingSelection.folders.isEmpty, pendingSelection.files.count == 1,
               let file = pendingSelection.files.first, SevenZipSource.single(file) {
                Button("输入密码阅读 7Z") { presentArchive(SevenZipSelection(sets: [SevenZipSource(first: file, grants: [file])])) }
            }
            Button("加入书架") { startImport(pendingSelection) }
            if pendingSelection.folders.isEmpty, !pendingSelection.files.isEmpty, pendingSelection.files.allSatisfy({
                FormatSniffer.knownFormat(forExtension: $0.pathExtension)?.isComicArchive == true
            }) {
                Button("按压缩包内文件夹分册") { startImport(pendingSelection, splitArchives: true) }
            }
            if pendingSelection.folders.isEmpty, pendingSelection.files.count == 1 {
                Button("临时阅读，不加入书架") {
                    guard let url = pendingSelection.files.first else { return }
                    prepareReader { try await importer.temporarySession(url: url) }
                }
                Button("仅查看文件信息") {
                    guard let url = pendingSelection.files.first else { return }
                    perform {
                        temporaryFile = try await importer
                            .open(url: url, mode: .temporary)
                            .openedFile
                    }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            L10n.text("从书架移除？"),
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("从书架隐藏", role: .destructive) {
                guard let item = pendingRemoval else { return }
                pendingRemoval = nil
                perform {
                    try await store.remove(itemIDs: [item.id])
                }
            }
            Button("取消", role: .cancel) {
                pendingRemoval = nil
            }
        } message: {
            Text("只从书架隐藏，不会删除“文件”App 中的源文件。")
        }
        .sheet(item: $renamingItem) { item in
            let presentation = FileActionPresentation(
                item: item,
                managedRelativePath: store.managedPathsByItemID[item.id]
            )
            RenameSheet(
                item: item,
                changesSourceFile: presentation.canMoveManagedFile
            ) { name in
                perform {
                    if presentation.canMoveManagedFile {
                        try await store.renameManagedFile(item: item, to: name)
                    } else {
                        try await store.rename(itemID: item.id, to: name)
                    }
                }
            }
        }
        .sheet(item: $movingManagedItem) { item in
            if let relativePath = store.managedPathsByItemID[item.id] {
                ManagedFileMoveSheet(
                    item: item,
                    currentRelativePath: relativePath,
                    folderPaths: store.managedFolderPaths
                ) { destination in
                    perform {
                        try await store.moveManagedFile(
                            item: item,
                            toRelativeDirectory: destination
                        )
                    }
                }
            }
        }
        .sheet(item: $categoryDraft) { draft in
            CategoryEditor(draft: draft, store: store) { folder in
                endSelectionMode()
                enterFiles(.folder(folder.id))
            }
        }
        .confirmationDialog(
            L10n.text("删除分类"),
            isPresented: Binding(get: { deletingCategory != nil }, set: { if !$0 { deletingCategory = nil } }),
            titleVisibility: .visible, presenting: deletingCategory
        ) { folder in
            Button("删除分类", role: .destructive) {
                perform { try await store.deleteCategory(folder) }
            }
            Button("取消", role: .cancel) {}
        } message: { folder in
            Text(L10n.text("删除「%@」后，书籍将回到未分类。原文件和阅读进度保留。", folder.name))
        }
        .sheet(item: $temporaryFile) { file in
            NavigationStack {
                Form {
                    LabeledContent("文件名", value: file.originalFileName)
                    LabeledContent("格式", value: file.format.rawValue.uppercased())
                    LabeledContent(
                        L10n.text("位置"),
                        value: file.url.deletingLastPathComponent().lastPathComponent
                    )
                }
                .navigationTitle(L10n.text("文件"))
            }
        }
        .sheet(isPresented: $showIgnoredItems) {
            IgnoredItemsView(
                items: store.ignoredSources,
                onRestore: { relativePath in
                    perform {
                        try await store.restoreIgnoredSource(relativePath: relativePath)
                    }
                },
                onClear: { relativePath in
                    perform {
                        try await store.clearIgnoredSource(relativePath: relativePath)
                    }
                }
            )
        }
        .sheet(isPresented: $showSettings) {
            if let themeStore {
                NavigationStack {
                    SettingsView(
                        themeStore: themeStore,
                        assetStore: themeAssetStore
                    )
                }
                .environment(\.locale, L10n.locale)
            }
        }
        .confirmationDialog(
            L10n.text("从书架移除 %@ 项？", String(selectedItemIDs.count)),
            isPresented: $showBatchRemovalConfirmation,
            titleVisibility: .visible
        ) {
            Button("从书架隐藏", role: .destructive) {
                removeSelectedItems()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只从书架隐藏，不会删除“文件”App 中的源文件。")
        }
    }

    private func sevenZipPage(_ input: SevenZipSelection) -> SevenZipChooser {
        let callback: (() -> Void)? = hasBooks ? { returnHome() } : nil
        return SevenZipChooser(selection: input, isPrivate: isPrivate, allowed: { allowed($0) },
                               home: callback, importFiles: { selection in
            sevenZip = nil
            startImport(selection)
        })
    }

    private var libraryPages: some View {
        pickerPages
        .fullScreenCover(item: $sevenZip) { source in
            sevenZipPage(source)
        }
        .fullScreenCover(item: $readerSession) { session in
            ReaderView(
                session: session,
                loader: imagePageLoader,
                onProgress: { progress in
                    if !session.isTemporary {
                        deskSelection = session.id
                        store.recordReading(itemID: session.id, progress: progress)
                    }
                },
                onClose: { store.commitProgress(); readerSession = nil },
                onReturnHome: hasBooks ? {
                    store.commitProgress()
                    readerSession = nil
                    returnHome()
                } : nil
            )
            .interactiveDismissDisabled()
        }
        .overlay {
            if importTask != nil || isPreparingReader {
                ZStack {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(isPreparingReader ? L10n.text("正在打开阅读器") : L10n.text("正在按目录整理书籍"))
                            .font(.headline)
                        Button("取消", role: .cancel) {
                            if isPreparingReader {
                                readerPreparationTask?.cancel()
                            } else {
                                importTask?.cancel()
                            }
                        }
                    }
                    .padding(20)
                    .background(
                        .regularMaterial,
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                }
            }
        }
        .overlay(alignment: .top) {
            if let categoryNotice {
                Label(categoryNotice, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold()).padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 12)
                    .allowsHitTesting(false)
                    .task(id: categoryNotice) {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        self.categoryNotice = nil
                    }
            }
        }
    }

    var body: some View {
        libraryPages
        .onChange(of: hasBooks) { _, available in if !available { showDesk = false } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if ready && !isSelectionMode && review == nil && importTask == nil { reviewNotice }
        }
        .safeAreaInset(edge: .bottom) {
            if store.syncSummary != nil || (isSelectionMode && !selectedItemIDs.isEmpty) {
                VStack(spacing: 0) {
                    if let summary = store.syncSummary {
                        HStack(spacing: 12) {
                            Text(summary)
                                .font(.footnote)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            Button {
                                store.syncSummary = nil
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .accessibilityLabel("关闭同步结果")
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                    }

                    if isSelectionMode && !selectedItemIDs.isEmpty {
                        if store.syncSummary != nil {
                            Divider()
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.text("已选择 %@ 项", String(selectedItemIDs.count)))
                                .font(.footnote)
                                .lineLimit(1)
                            HStack(spacing: 12) {
                                Menu {
                                    Button("新建分类", systemImage: "plus") {
                                        categoryDraft = CategoryDraft(preselected: selectedItemIDs)
                                    }
                                    ForEach(store.folders) { folder in
                                        Button(folder.name) { categorize(selectedItemIDs, folder.id) }
                                    }
                                    Divider()
                                    Button("移出分类", systemImage: "tag.slash") { categorize(selectedItemIDs, nil) }
                                } label: {
                                    Label("归入分类", systemImage: "tag").frame(maxWidth: .infinity)
                                }
                                .accessibilityIdentifier("batch-move-library-items")
                                Button {
                                    showBatchRemovalConfirmation = true
                                } label: {
                                    Label("从书架移除", systemImage: "trash")
                                        .frame(maxWidth: .infinity)
                                }
                                .foregroundStyle(.red)
                                .accessibilityIdentifier("batch-remove-library-items")
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 72)
                    }
                }
                .background(.regularMaterial)
            }
        }
        .task(id: store.generation, priority: .utility) {
            await store.indexStatistics()
        }
        .onChange(of: store.sort) { _, value in if !isPrivate { savedSort = value } }
        .onChange(of: store.filter) { _, _ in selectedItemIDs.removeAll() }
        .task {
            await prepareLibrary()
        }
        .onChange(of: scenePhase) { _, phase in
            guard ready, phase == .active, readerSession == nil, sevenZip == nil, review == nil, importTask == nil, !showRelocationPicker, !store.isSynchronizing else { return }
            Task { await store.checkOnOpen() }
        }
        .task(id: showDesk) {
            guard showDesk, ready else { return }
            // Stage the all-files page after it is offscreen, before the next pull.
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard showDesk else { return }
            store.selectedManagedPath = nil
            store.selectedScope = .all
            store.searchText = ""
            store.filter = .all
        }
        .onChange(of: store.selectedScope) { _, _ in
            selectedItemIDs.removeAll()
        }
        .onChange(of: store.selectedManagedPath) { _, _ in
            selectedItemIDs.removeAll()
        }
        .onChange(of: store.searchText) { _, _ in
            selectedItemIDs.removeAll()
        }
        .onDisappear {
            importTask?.cancel()
            readerPreparationTask?.cancel()
        }
        .alert(
            L10n.text("部分内容未导入"),
            isPresented: Binding(
                get: { importWarning != nil },
                set: { if !$0 { importWarning = nil } }
            )
        ) {
            Button("好") { importWarning = nil }
        } message: {
            Text(importWarning ?? "")
        }
        .alert(
            L10n.text("操作失败"),
            isPresented: Binding(
                get: { store.lastError != nil },
                set: { if !$0 { store.lastError = nil } }
            )
        ) {
            Button("好") {
                store.lastError = nil
            }
        } message: {
            Text(store.lastError ?? "")
        }
    }

    @MainActor
    private func prepareLibrary() async {
        // A full-screen reader can trigger another appearance of the shelf.
        // Only run migrations and install bundled books on initial setup.
        guard !ready, !Task.isCancelled else { return }
        if !isPrivate { store.sort = savedSort }
        do {
            try await sampleRepository?.splitLegacyDirectories()
        } catch is CancellationError { return }
        catch { store.report(error) }
        guard !Task.isCancelled else { return }
        do {
            try await sampleRepository?.installSamples(using: importer)
        } catch is CancellationError { return }
        catch { store.report(error) }
        do {
            try await store.load()
        } catch is CancellationError { return }
        catch { store.report(error) }
        guard !Task.isCancelled else { return }
        ready = true
        if isPrivate { showDesk = hasBooks } else if !hasBooks { showDesk = false }
        await store.checkOnOpen()
    }

    private var canSwipeHome: Bool {
        filesAtBottom && bottomLocation == store.selectedManagedPath && !searching && !isSelectionMode && hasBooks
    }

    private var hasBooks: Bool { store.items.contains { $0.status == .available } }

    // ShelfPager keeps the desk mounted when browsing files.
    private var deskKeysEnabled: Bool {
        showDesk && ready && scenePhase == .active && !searching
            && readerSession == nil && sevenZip == nil && !isPreparingReader && !showSettings && editingItem == nil
            && !showPicker && !showFolderPicker && !showFolderPickerGuidance && !showOpenMode
            && review == nil && categoryDraft == nil && deletingCategory == nil && temporaryFile == nil && importTask == nil
            && importWarning == nil && store.lastError == nil
    }

    private var desk: some View {
        ReadingDesk(books: store.homeBooks, total: store.items.count, loader: shelfCoverLoader,
                    selected: $deskSelection, keysEnabled: deskKeysEnabled,
                    open: startReader, edit: { editingItem = $0 },
                    folders: store.folders, createCategory: { categoryDraft = CategoryDraft(preselected: [$0.id]) },
                    categorize: { categorize([$0.id], $1) },
                    allFiles: { enterFiles(.all) }, recent: { enterFiles(.recent) }) {
            Button {
                enterFiles(.all)
                searching = true
            } label: { Image(systemName: "magnifyingglass").frame(width: 44, height: 44) }
            .accessibilityLabel("搜索书架")
            if isPrivate {
                lockButton("desk-lock").font(.title2)
            } else if themeStore != nil {
                Button { showSettings = true } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }
                    .accessibilityLabel("设置").accessibilityIdentifier("open-settings")
            }
            addMenu(identifier: "desk-add-menu").labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
    }

    private func enterFiles(_ scope: LibraryScope) {
        store.searchText = ""
        selectScope(scope)
    }

    private func returnHome() {
        guard !isSelectionMode, hasBooks else { return }
        searching = false
        showDesk = true
    }

    private var fileBrowser: some View {
        Group {
            if widthClass == .regular && !store.items.isEmpty {
                NavigationSplitView {
                    LibrarySidebar(
                        selection: sidebarSelection,
                        folders: store.folders,
                        counts: store.categoryCounts, newCategory: { categoryDraft = CategoryDraft() },
                        editCategory: { categoryDraft = CategoryDraft(folder: $0) },
                        deleteCategory: { deletingCategory = $0 },
                        managedHierarchy: store.browseHierarchy
                    )
                    .scrollContentBackground(.hidden)
                    .background { WelcomePaper().ignoresSafeArea() }
                    .environment(\.colorScheme, .light)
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

    private var libraryContent: some View {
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

    @ViewBuilder private var shelf: some View {
        if isWelcome {
            if store.isSynchronizing {
                ProgressView("正在整理书架")
            } else {
                EmptyShelfView(openFile: { showPicker = true }, openFolder: chooseFolder)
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
                                onEdit: { editingItem = $0 },
                                isRecent: isRecent,
                                sort: store.selectedManagedPath == nil ? $store.sort : $store.directorySort,
                                onRename: { renamingItem = $0 },
                                onMoveManagedFile: { movingManagedItem = $0 },
                                onNewCategory: { categoryDraft = CategoryDraft(preselected: [$0.id]) },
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
    private func directoryLinks(_ listing: LibraryStore.DirectoryListing) -> some View {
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

    private var isRecent: Bool { store.selectedScope == .recent && store.selectedManagedPath == nil }

    private func startReview(_ mode: LibraryReviewMode) {
        if mode == .duplicates { store.hasNameMatches = false }
        store.missingCount = 0
        store.uncertainCount = 0
        review = mode
    }

    @ViewBuilder private var reviewNotice: some View {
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

    private var searchBar: some View {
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

    @ViewBuilder private var categoryBar: some View {
        if let folder = store.currentCategory {
            HStack {
                Label(folder.name, systemImage: "tag.fill")
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("添加书籍", systemImage: "plus") { categoryDraft = CategoryDraft(folder: folder) }
                    .buttonStyle(.bordered).accessibilityIdentifier("category-add")
                Menu {
                    Button("管理分类", systemImage: "pencil") { categoryDraft = CategoryDraft(folder: folder) }
                    Button("删除分类", systemImage: "trash", role: .destructive) { deletingCategory = folder }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                }
                .accessibilityLabel("管理分类").accessibilityIdentifier("category-actions")
            }.padding(.vertical, 4)
        } else if widthClass == .compact && store.selectedManagedPath == nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button("新建分类", systemImage: "plus") { categoryDraft = CategoryDraft() }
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

    private var filters: some View {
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

    @ToolbarContentBuilder private var libraryToolbar: some ToolbarContent {
        if isSelectionMode {
            ToolbarItem(placement: .topBarLeading) {
                Button("全选") { selectedItemIDs = Set(store.visibleItems.map(\.id)) }
                    .accessibilityIdentifier("select-all-library-items")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("完成", action: endSelectionMode)
                    .accessibilityIdentifier("finish-library-selection")
            }
        } else {
            if isWelcome || widthClass == .compact {
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
            }
            if hasBooks {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: returnHome) {
                        let title = L10n.text("书桌")
                        if widthClass == .compact && title.count > 6 {
                            Label(title, systemImage: "chevron.up").labelStyle(.iconOnly)
                        } else {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.up")
                                Text(title)
                            }
                        }
                    }.accessibilityIdentifier("return-home")
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button("全部文件", systemImage: "books.vertical") { selectScope(.all) }
                    Button("最近阅读", systemImage: "clock") { selectScope(.recent) }
                    Button("未分类", systemImage: "tray") { selectScope(.uncategorized) }
                    Button("失联文件", systemImage: "exclamationmark.triangle") { selectScope(.unavailable) }
                    if !store.folders.isEmpty {
                        Section("我的分类") {
                            ForEach(store.folders) { folder in
                                Button(folder.name) { enterFiles(.folder(folder.id)) }
                            }
                        }
                    }
                    if !store.browseHierarchy.root.children.isEmpty {
                        Section("文件夹") {
                            ForEach(store.browseHierarchy.root.children) { folder in
                                Button(folder.name) { store.filter = .all; store.selectedManagedPath = folder.id }
                                    .accessibilityIdentifier("managed-location-\(folder.id)")
                            }
                        }
                    }
                    if !isPrivate {
                        Button("已忽略项目", systemImage: "eye.slash") { showIgnoredItems = true }
                            .accessibilityIdentifier("ignored-items")
                    }
                } label: {
                    if isWelcome {
                        HStack(spacing: 9) {
                            Image(systemName: "books.vertical.fill").font(.title3)
                            Text(isPrivate ? L10n.text("隐私书架") : L10n.text("书架")).font(.headline)
                            Image(systemName: "chevron.down").font(.caption2.bold())
                        }
                        .padding(.horizontal, 4)
                    } else {
                        Label(selectedLocationTitle, systemImage: "folder")
                    }
                }
                .accessibilityIdentifier("library-location-menu")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if !store.items.isEmpty {
                    Button("选择", systemImage: "checkmark.circle") { isSelectionMode = true }
                        .accessibilityIdentifier("select-library-items")
                }
                if isPrivate {
                    lockButton("shelf-lock")
                } else if themeStore != nil {
                    Button("设置", systemImage: "gearshape") { showSettings = true }
                        .accessibilityIdentifier("open-settings")
                }
                addMenu(identifier: "add-menu")
            }
        }
    }

    private func lockButton(_ identifier: String) -> some View {
        Button {
            privacy.lock(window: readerWindow)
        } label: {
            Image(systemName: "lock.fill").frame(minWidth: 36, minHeight: 38)
        }
        .accessibilityLabel("锁定并退出")
        .accessibilityIdentifier(identifier)
    }

    private func addMenu(identifier: String) -> some View {
        Menu("添加", systemImage: "plus") {
            Button("打开文件", systemImage: "doc.badge.plus") { showPicker = true }
                .accessibilityIdentifier("menu-open-file")
            Button("导入文件夹（含子文件夹）", systemImage: "folder", action: chooseFolder)
                .accessibilityIdentifier("menu-open-folder")
            Divider()
            if let sampleRepository, store.items.filter({ $0.sample != nil }).count < SampleBook.allCases.count {
                Button("恢复内置样书", systemImage: "books.vertical") {
                    perform {
                        try await sampleRepository.installSamples(using: importer, restoring: true)
                        try await store.load()
                        returnHome()
                    }
                }
            }
            Button("新建分类", systemImage: "tag") { categoryDraft = CategoryDraft() }
                .accessibilityIdentifier("menu-new-category")
            if !isPrivate {
                Button("扫描“本地阅读”文件夹", systemImage: "arrow.clockwise") {
                    Task { await store.checkOnOpen() }
                }
                .disabled(store.isSynchronizing)
                .accessibilityIdentifier("sync-managed-library")
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private func chooseFolder() {
        if FolderPickerGuidance.shouldPresent(hasCompletedSelection: hasCompletedImageFolderSelection) {
            showFolderPickerGuidance = true
        } else {
            showFolderPicker = true
        }
    }

    private func relocate(_ item: ShelfItem) {
        relocatingItem = item
        showRelocationPicker = true
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await operation()
            } catch {
                store.report(error)
            }
        }
    }

    private var sidebarSelection: Binding<LibrarySidebarSelection?> {
        Binding(
            get: {
                if let managedPath = store.selectedManagedPath {
                    return .managedPath(managedPath)
                }
                return .scope(store.selectedScope)
            },
            set: { selection in
                guard selection != nil else { return }
                searching = false
                endSelectionMode()
                store.searchText = ""
                store.filter = .all
                switch selection {
                case .managedPath(let path):
                    store.selectedManagedPath = path
                case .scope(let scope):
                    store.selectedManagedPath = nil
                    store.selectedScope = scope
                case nil:
                    break
                }
            }
        )
    }

    private var selectedLocationTitle: String {
        if let path = store.selectedManagedPath {
            return path
        }
        switch store.selectedScope {
        case .all:
            return isPrivate ? L10n.text("隐私书架") : L10n.text("全部文件")
        case .uncategorized:
            return L10n.text("未分类")
        case .recent:
            return L10n.text("最近阅读")
        case .unavailable:
            return L10n.text("失联文件")
        case .folder(let id):
            return store.folders.first(where: { $0.id == id })?.name ?? L10n.text("书架文件夹")
        }
    }

    private func selectScope(_ scope: LibraryScope) {
        store.filter = .all
        store.selectedManagedPath = nil
        store.selectedScope = scope
        showDesk = false
    }

    private func endSelectionMode() {
        selectedItemIDs.removeAll()
        isSelectionMode = false
    }

    private func categorize(_ ids: Set<UUID>, _ folderID: UUID?) {
        guard !ids.isEmpty else { return }
        perform {
            try await store.move(itemIDs: Array(ids), to: folderID)
            endSelectionMode()
            let name = store.folders.first { $0.id == folderID }?.name ?? L10n.text("未分类")
            categoryNotice = L10n.text("已移至「%@」", name)
        }
    }

    private func removeSelectedItems() {
        let itemIDs = Array(selectedItemIDs)
        guard !itemIDs.isEmpty else { return }
        perform {
            try await store.remove(itemIDs: itemIDs)
            endSelectionMode()
        }
    }

    private func startImport(_ selection: ImportSelection, splitArchives: Bool = false) {
        guard importTask == nil else { return }
        let destination = showDesk ? nil : store.currentCategory
        importTask = Task { @MainActor in
            defer { importTask = nil }
            var failures: [String] = []
            var importedIDs: [UUID] = []
            var parent: String?
            for url in selection.folders {
                do {
                    try Task.checkCancellation()
                    let result = try await directoryImporter.importSelection(url: url, files: importer)
                    failures.append(contentsOf: result.failures)
                    guard !result.books.isEmpty else { continue }
                    hasCompletedImageFolderSelection = true
                    importedIDs.append(contentsOf: result.books.map { $0.item.id })
                    if selection.folders.count == 1, selection.files.isEmpty,
                       result.books.contains(where: { $0.source.displayLocation.contains("/") }) {
                        parent = url.lastPathComponent
                    }
                } catch is CancellationError {
                    break
                } catch {
                    failures.append(url.lastPathComponent + " · " + error.localizedDescription)
                }
            }
            for url in selection.files {
                do {
                    try Task.checkCancellation()
                    if splitArchives {
                        importedIDs += try await importer.addArchiveFolders(url: url)
                    } else if let item = try await importer.open(url: url, mode: .addToShelf).shelfItem {
                        importedIDs.append(item.id)
                    }
                } catch is CancellationError {
                    break
                } catch {
                    failures.append(url.lastPathComponent + " · " + error.localizedDescription)
                }
            }
            do {
                // A cancelled batch can still contain previously committed books.
                let imported = !importedIDs.isEmpty
                if imported {
                    if let destination, store.folders.contains(where: { $0.id == destination.id }) {
                        do {
                            try await Task { try await store.move(itemIDs: importedIDs, to: destination.id) }.value
                            enterFiles(.folder(destination.id))
                        } catch {
                            try await store.load()
                            throw error
                        }
                    } else {
                        try await Task { try await store.load() }.value
                        enterFiles(.all)
                        if let parent { store.showImportedFolder(parent) }
                    }
                    store.checkForNameMatches(imported: Set(importedIDs))
                }
                if !failures.isEmpty {
                    let message = L10n.text("有 %@ 项未导入。", String(failures.count)) + "\n" + failures.prefix(3).joined(separator: "\n")
                    if imported { importWarning = message } else { store.lastError = message }
                }
            } catch {
                store.report(error)
            }
        }
    }

    private func startReader(item: ShelfItem) {
        if item.status == .unavailable {
            relocate(item)
            return
        }
        prepareReader {
            await store.flushReadingProgress()
            return try await readerPreparation.prepare(itemID: item.id)
        }
    }

    private func prepareReader(_ prepare: @escaping @MainActor () async throws -> ReaderSession) {
        readerPreparationTask?.cancel()
        let requestID = UUID()
        readerPreparationRequestID = requestID
        isPreparingReader = true
        readerPreparationTask = Task { @MainActor in
            defer {
                if readerPreparationRequestID == requestID {
                    isPreparingReader = false
                    readerPreparationTask = nil
                    readerPreparationRequestID = nil
                }
            }
            do {
                let session = try await prepare()
                try Task.checkCancellation()
                guard readerPreparationRequestID == requestID else { return }
                readerSession = session
            } catch is CancellationError {
            } catch {
                guard readerPreparationRequestID == requestID else { return }
                store.report(error)
            }
        }
    }
}

/// Both pages stay mounted. Only these offsets follow the finger, leaving the
/// split view, scroll position and decoded covers intact between visits.
private struct ShelfPager<Desk: View, Files: View>: View {
    let showDesk: Bool
    let canReturn: Bool
    let openFiles: () -> Void
    let openDesk: () -> Void
    @ViewBuilder let desk: Desk
    @ViewBuilder let files: Files

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var translation: CGFloat = 0
    @State private var eligible: Bool?
    @GestureState private var tracking = false

    private var settle: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.34, bounce: 0)
    }

    var body: some View {
        GeometryReader { area in
            let height = max(1, area.size.height + area.safeAreaInsets.top + area.safeAreaInsets.bottom)
            let y = min(height, max(0, (showDesk ? 0 : height) + translation))
            ZStack {
                files
                    .offset(y: reduceMotion ? 0 : y - height)
                    .opacity(reduceMotion && showDesk ? 0 : 1)
                    .allowsHitTesting(!showDesk).accessibilityHidden(showDesk)
                desk
                    .offset(y: reduceMotion ? 0 : y)
                    .opacity(reduceMotion && !showDesk ? 0 : 1)
                    .allowsHitTesting(showDesk).accessibilityHidden(!showDesk)
            }
            // Keep a continuous paper surface beneath the moving pages. Safe
            // area expansion can otherwise disappear mid-drag on iPad.
            .background(WelcomePaper().ignoresSafeArea())
            .animation(settle, value: showDesk)
            .contentShape(Rectangle())
            .simultaneousGesture(pan(height: height))
            .onChange(of: tracking) { _, active in
                if !active { resetPan() }
            }
        }
    }

    private func pan(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($tracking) { _, isTracking, _ in isTracking = true }
            .onChanged { drag in
                let delta = drag.translation
                if eligible == nil {
                    // Latch the direction and scroll boundary at the start of a swipe.
                    eligible = abs(delta.height) > abs(delta.width) * 1.2 &&
                        (showDesk ? delta.height > 0 : canReturn && delta.height < 0)
                }
                guard eligible == true, !reduceMotion else { return }
                translation = showDesk ? max(0, delta.height) : min(0, delta.height)
            }
            .onEnded { drag in
                defer { resetPan() }
                guard eligible == true else { return }
                let direction: CGFloat = showDesk ? 1 : -1
                let distance = direction * drag.translation.height
                let predicted = direction * drag.predictedEndTranslation.height
                guard distance > min(height * 0.15, 104) || (distance > 36 && predicted > 140) else { return }
                if showDesk { openFiles() } else { openDesk() }
            }
    }

    private func resetPan() {
        eligible = nil
        if translation != 0 { withAnimation(settle) { translation = 0 } }
    }
}
