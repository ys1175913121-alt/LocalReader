import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(PrivacyController.self) var privacy
    @Environment(\.readerWindowID) var readerWindow
    @Environment(\.isPrivateLibrary) var isPrivate
    @Environment(\.scenePhase) var scenePhase
    @AppStorage("hasCompletedImageFolderSelectionV2")
    var hasCompletedImageFolderSelection = false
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

    @State var router: LibraryRouter
    var showDesk: Bool {
        get { router.showDesk }
        nonmutating set { router.showDesk = newValue }
    }
    @State var showFolderPickerGuidance = false
    @State var importTask: Task<Void, Never>?
    @State var importWarning: String?
    @State var reviewRelocation: ShelfItem?
    @State var relocatingItem: ShelfItem?
    @State var deskSelection: UUID?
    @State var ready = false
    @State var bottomLocation: String?
    @State var filesAtBottom = false
    @FocusState var searching: Bool
    @AppStorage("library.sort") var savedSort = ShelfSort.newest
    @State var deletingCategory: ShelfFolder?
    @State var categoryNotice: String?
    @State var pendingSelection = ImportSelection()
    @State var showOpenMode = false
    @State var pendingRemoval: ShelfItem?
    @State var readerPreparationTask: Task<Void, Never>?
    @State var readerPreparationRequestID: UUID?
    @State var isPreparingReader = false
    @State var isSelectionMode = false
    @State var selectedItemIDs: Set<UUID> = []
    @State var showBatchRemovalConfirmation = false
    @Environment(\.horizontalSizeClass) var widthClass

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
        _router = State(initialValue: LibraryRouter(showDesk: sampleRepository != nil))
        self.importer = importer
        self.directoryImporter = directoryImporter
        self.relocation = relocation
        self.readerPreparation = readerPreparation
        self.imagePageLoader = imagePageLoader
        self.shelfCoverLoader = shelfCoverLoader
        self.themeStore = themeStore
        self.themeAssetStore = themeAssetStore
    }

    var libraryPage: ResolvedThemePage {
        themeStore?.resolvedPage(slot: .library) ?? .fallback
    }

    var isWelcome: Bool {
        store.items.isEmpty && store.selectedScope == .all && store.searchText.isEmpty
    }

    var libraryTint: Color {
        if !isWelcome && libraryPage.isEnabled { return Color(hex: libraryPage.accentColorHex) }
        return WelcomePaper.ink
    }

    var pickerPages: some View {
        Group {
            if showDesk && !ready {
                WelcomePaper().ignoresSafeArea().overlay { ProgressView("正在整理书架") }
            } else {
                ShelfPager(showDesk: showDesk, canReturn: canSwipeHome,
                           openFiles: { enterFiles(.all) }, openDesk: returnHome) {
                    if hasBooks {
                        desk.tint(WelcomePaper.ink)
                    }
                } files: {
                    fileBrowser.tint(libraryTint)

                }
            }
        }
        .tint(showDesk ? WelcomePaper.ink : libraryTint)

        .sheet(item: $router.sheet, onDismiss: {
            if let item = reviewRelocation {
                reviewRelocation = nil
                relocate(item)
            }
        }) { sheetContent($0.value) }
        .confirmationDialog(
            L10n.text("导入文件夹（含子文件夹）"),
            isPresented: $showFolderPickerGuidance,
            titleVisibility: .visible
        ) {
            Button("打开“文件”") {
                showFolderPickerGuidance = false
                Task { @MainActor in
                    await Task.yield()
                    router.present(.folder)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("进入父文件夹，点一次右上角“打开”即可。所有子文件夹会自动导入，原目录保留。每个文件夹的图片单独成册，PDF、电子书和漫画压缩包各自成书。")
        }
        .confirmationDialog("如何打开所选文件？", isPresented: $showOpenMode) {
            if pendingSelection.folders.isEmpty, pendingSelection.files.count == 1,
               let file = pendingSelection.files.first, SevenZipSource.single(file) {
                Button("输入密码阅读 7Z") { presentArchive(SevenZipSelection(sets: [SevenZipSource(first: file, grants: [file])])) }
            }
            if pendingSelection.folders.isEmpty, pendingSelection.files.count == 1,
               let file = pendingSelection.files.first, ["zip", "cbz"].contains(file.pathExtension.lowercased()) {
                Button("输入密码阅读 ZIP") { presentArchive(SevenZipSelection(sets: [SevenZipSource(first: file, grants: [file])])) }
            }
            if pendingSelection.folders.isEmpty, pendingSelection.files.count == 1,
               let file = pendingSelection.files.first, ["rar", "cbr"].contains(file.pathExtension.lowercased()) {
                Button("输入密码阅读 RAR") { presentArchive(SevenZipSelection(sets: [SevenZipSource(first: file, grants: [file])])) }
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
                        let file = try await importer
                            .open(url: url, mode: .temporary)
                            .openedFile
                        router.present(.details(file))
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

    var body: some View {
        libraryPages
        .onChange(of: hasBooks) { _, available in if !available { showDesk = false } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if ready && !isSelectionMode && router.idle && importTask == nil { reviewNotice }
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
                                        router.present(.category(CategoryDraft(preselected: selectedItemIDs)))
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
            guard ready, phase == .active, router.idle, importTask == nil, !store.isSynchronizing else { return }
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
    func prepareLibrary() async {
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

    var canSwipeHome: Bool {
        filesAtBottom && bottomLocation == store.selectedManagedPath && !searching && !isSelectionMode && hasBooks
    }

    var hasBooks: Bool { store.items.contains { $0.status == .available } }

    // ShelfPager keeps the desk mounted when browsing files.
    var deskKeysEnabled: Bool {
        showDesk && ready && scenePhase == .active && !searching
            && router.idle && !isPreparingReader && !showFolderPickerGuidance && !showOpenMode
            && deletingCategory == nil && importTask == nil
            && importWarning == nil && store.lastError == nil
    }

    var desk: some View {
        ReadingDesk(books: store.homeBooks, total: store.items.count, loader: shelfCoverLoader,
                    selected: $deskSelection, keysEnabled: deskKeysEnabled,
                    open: startReader, edit: { router.present(.editor($0)) },
                    folders: store.folders, createCategory: { router.present(.category(CategoryDraft(preselected: [$0.id]))) },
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
                Button { router.present(.settings) } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }
                    .accessibilityLabel("设置").accessibilityIdentifier("open-settings")
            }
            addMenu(identifier: "desk-add-menu").labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
    }

    func enterFiles(_ scope: LibraryScope) {
        store.searchText = ""
        selectScope(scope)
    }

    func returnHome() {
        guard !isSelectionMode, hasBooks else { return }
        searching = false
        showDesk = true
    }

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await operation()
            } catch {
                store.report(error)
            }
        }
    }

}
