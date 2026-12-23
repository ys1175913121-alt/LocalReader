import SwiftUI

struct SevenZipSelection: Identifiable {
    let id = UUID()
    let sets: [SevenZipSource]
    var otherFiles: ImportSelection? = nil
    var savedItem: ShelfItem? = nil
}

struct SevenZipChooser: View {
    let selection: SevenZipSelection
    let store: LibraryStore
    let isPrivate: Bool
    let allowed: ([URL]) -> Bool
    let home: (() -> Void)?
    let importFiles: (ImportSelection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: SevenZipSource?

    var body: some View {
        if let chosen {
            SevenZipView(source: chosen, store: store, isPrivate: isPrivate, allowed: allowed, home: home,
                         back: { self.chosen = nil }).id(chosen.id)
        } else if selection.sets.count == 1, selection.otherFiles == nil, let set = selection.sets.first {
            SevenZipView(source: set, store: store, savedItem: selection.savedItem, isPrivate: isPrivate, allowed: allowed, home: home)
        } else {
            ZStack {
                WelcomePaper().ignoresSafeArea()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Label("7Z", systemImage: "doc.zipper").font(.headline)
                            Spacer()
                            Button("关闭") { dismiss() }.frame(minHeight: 44)
                        }
                        Text("选择压缩包").font(.title.bold()).padding(.bottom, 6)
                        ForEach(selection.sets) { set in
                            Button { chosen = set } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "doc.zipper").font(.title2)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(set.first.deletingPathExtension().lastPathComponent)
                                            .font(.headline).multilineTextAlignment(.leading)
                                        Text(set.first.deletingLastPathComponent().lastPathComponent)
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption)
                                }.padding(16).background(WelcomePaper.card, in: RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("seven-set")
                        }
                        if let files = selection.otherFiles {
                            Button("导入其他文件到书架", systemImage: "books.vertical") { importFiles(files) }
                                .frame(minHeight: 44).accessibilityIdentifier("seven-import-others")
                        }
                    }.padding(24).frame(maxWidth: 540).frame(maxWidth: .infinity)
                }
            }
            .foregroundStyle(WelcomePaper.ink).tint(WelcomePaper.ink)
        }
    }
}

struct SevenZipView: View {
    let store: LibraryStore
    let savedItem: ShelfItem?
    @State private var remember = false
    @State private var hasSavedKey = false
    @State private var canRemember = false
    @State private var activeShelfID: UUID?
    @State private var source: SevenZipSource
    let isPrivate: Bool
    let back: (() -> Void)?
    let allowed: ([URL]) -> Bool
    let home: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var password = ""
    @State private var revealed = false
    @State private var picking = false
    @State private var operation: Task<Void, Never>?
    @State private var failure: String?
    @State private var books: SevenZipBooks?
    @State private var selected: ReaderSession?
    @State private var progress: [Int: ReadingProgress] = [:]
    @State private var catalogue: SevenZipCatalogue?
    @State private var activeBook: SevenZipCatalogue.Book?
    @State private var meter: ArchiveProgress?
    @State private var issues: [Int: String] = [:]
    @State private var volumeCount: Int?
    @FocusState private var editing: Bool

    init(source: SevenZipSource, store: LibraryStore, savedItem: ShelfItem? = nil, isPrivate: Bool, allowed: @escaping ([URL]) -> Bool,
         home: (() -> Void)?, back: (() -> Void)? = nil) {
        self.store = store
        self.savedItem = savedItem
        self.isPrivate = isPrivate
        self.back = back
        _source = State(initialValue: source)
        self.allowed = allowed
        self.home = home
    }

    var body: some View {
        ZStack {
            if let session = selected, let books, let activeBook {
                ReaderView(session: session, loader: books.loader,
                           onProgress: { value in
                               progress[activeBook.id] = value
                               if let id = activeShelfID { store.recordReading(itemID: id, progress: value) }
                           },
                           onClose: { if savedItem != nil { close() } else { releaseBook() } },
                           onReturnHome: home.map { action in { close(); action() } })
                    .id(session.id)
            } else {
                ZStack {
                    WelcomePaper().ignoresSafeArea()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            HStack {
                                if let back {
                                    Button("选择压缩包", systemImage: "chevron.left") { cleanUp(); back() }
                                        .frame(minHeight: 44).accessibilityIdentifier("seven-back")
                                } else {
                                    Label(source.isZIP ? "ZIP" : source.isRAR ? "RAR" : "7Z", systemImage: "doc.zipper").font(.headline)
                                }
                                Spacer()
                                Button("关闭", action: close)
                                    .frame(minHeight: 44).accessibilityIdentifier("seven-close")
                            }
                            Text(savedItem?.displayName ?? source.first.lastPathComponent).font(.title2.bold())
                                .lineLimit(3).truncationMode(.middle)
                            if let meter {
                                pending(meter)
                            } else if let catalogue {
                                contents(catalogue)
                            } else {
                                unlockForm
                            }
                            if let failure {
                                Text(failure).foregroundStyle(.red).font(.callout)
                            }
                            if savedItem == nil {
                                Text("点分册旁的加号加入书架。临时阅读的进度只保留到关闭压缩包。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            if isPrivate {
                                Text("隐私模式不保存压缩包密码，切到后台会锁定。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }.padding(24).frame(maxWidth: 540).frame(maxWidth: .infinity)
                    }
                }

                .tint(WelcomePaper.ink)
                .foregroundStyle(WelcomePaper.ink)
            }
        }
        .interactiveDismissDisabled()
        .task(id: source.id) {
            let input = source
            do {
                let count = try await input.partCount()
                try Task.checkCancellation()
                volumeCount = count
                canRemember = !isPrivate && ArchiveKeychain.available
                if let savedItem, !isPrivate {
                    hasSavedKey = await ArchiveKeychain.contains(id: savedItem.id)
                }
                editing = !hasSavedKey
            } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
        .sheet(isPresented: $picking) {
            DocumentPicker(contentTypes: [.folder], allowsMultipleSelection: false, onPick: { urls in
                picking = false
                guard let folder = urls.first, allowed(urls) else { return }
                guard let next = SevenZipSource.folder(folder, matching: source.first.lastPathComponent)
                else { failure = SevenZipFailure.incomplete.localizedDescription; return }
                failure = nil
                volumeCount = nil
                source = next
            }, onCancel: { picking = false })
        }
        .onDisappear { cleanUp() }
        .onChange(of: phase) { _, value in
            if value != .active { revealed = false }
            if value == .background {
                password = ""
                if isPrivate { close() }
            }
        }
    }

    @ViewBuilder private var unlockForm: some View {
        if let volumeCount {
            if let savedItem, !isPrivate, hasSavedKey {
                Button("使用生物识别打开", systemImage: "person.badge.key") {
                    editing = false
                    operation = Task {
                        do {
                            let key = try await ArchiveKeychain.read(id: savedItem.id)
                            try Task.checkCancellation()
                            operation = nil
                            password = key
                            unlock()
                        } catch {
                            if !Task.isCancelled { failure = error.localizedDescription }
                            operation = nil
                        }
                    }
                }.disabled(operation != nil)
                Button("忘记已存密码", role: .destructive) {
                    do {
                        try ArchiveKeychain.remove(id: savedItem.id)
                        hasSavedKey = false
                        editing = true
                    } catch { failure = error.localizedDescription }
                }
            }
            if source.split {
                Text(L10n.text("已找到 %@ 个分卷", String(volumeCount))).foregroundStyle(.secondary)
            }
            HStack {
                Group {
                    if revealed { TextField("密码", text: $password) }
                    else { SecureField("密码", text: $password) }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($editing).submitLabel(.go).onSubmit(unlock)
                .accessibilityIdentifier("seven-password")
                Button {
                    revealed.toggle()
                    editing = true
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye").frame(width: 44, height: 48)
                }.accessibilityLabel(revealed ? Text("隐藏密码") : Text("显示密码"))
            }
            .padding(.leading, 14).background(WelcomePaper.card, in: RoundedRectangle(cornerRadius: 12))
            Text("无密码可留空").font(.footnote).foregroundStyle(.secondary)
            if savedItem != nil { rememberOption }

            Button(action: unlock) {
                Label(savedItem == nil ? LocalizedStringKey("查看目录") : LocalizedStringKey("继续阅读"), systemImage: savedItem == nil ? "list.bullet" : "book")
                    .foregroundStyle(WelcomePaper.onInk)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent).accessibilityIdentifier("seven-unlock")
        } else if failure == nil {
            ProgressView().frame(maxWidth: .infinity)
        }
        if source.split && (failure != nil || volumeCount == nil) {
            Button("选择分卷所在文件夹", systemImage: "folder") { picking = true }
                .frame(minHeight: 44)
        }
    }

    private func pending(_ meter: ArchiveProgress) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(activeBook?.title ?? L10n.text("正在读取目录…")).font(.headline)
            TimelineView(.periodic(from: meter.start, by: 0.2)) { timeline in
                let elapsed = max(0, Int(timeline.date.timeIntervalSince(meter.start)))
                let fraction = meter.fraction
                VStack(spacing: 10) {
                    if let fraction {
                        ProgressView(value: fraction)
                    } else {
                        ProgressView()
                    }
                    HStack {
                        Text(L10n.text("已用 %@ 秒", String(elapsed)))
                        Spacer()
                        if let fraction { Text(fraction, format: .percent.precision(.fractionLength(0))) }
                    }.font(.subheadline.monospacedDigit())
                }
            }
            Button(activeBook == nil ? "取消" : "取消解压", role: .cancel) {
                operation?.cancel()
            }.frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("seven-cancel")
        }.padding(18).background(WelcomePaper.card, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var rememberOption: some View {
        if !isPrivate && !hasSavedKey && canRemember {
            Toggle("用生物识别保存书架密码", isOn: $remember).font(.callout)
        }
    }

    private func pinned(_ book: SevenZipCatalogue.Book) -> ShelfItem? {
        let key = ArchiveShelfLink.key(source.first, book: book)
        return store.items.first { $0.fileFingerprint == key }
    }

    private func contents(_ list: SevenZipCatalogue) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text(source.isZIP || source.isRAR ? LocalizedStringKey("漫画按页读取，PDF 按分册打开。") : LocalizedStringKey("选择一本书，仅解压所选分册。"))
                .font(.subheadline).foregroundStyle(.secondary)
            if list.hasPassword && savedItem == nil { rememberOption }
            ForEach(list.books) { book in
                HStack(spacing: 8) {
                    Button { read(book, in: list) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: book.isPDF ? "doc.richtext" : "photo.stack").font(.title2)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(book.title).multilineTextAlignment(.leading).font(.headline)
                                if let error = issues[book.id] {
                                    Text(error).foregroundStyle(.red).font(.callout)
                                        .multilineTextAlignment(.leading)
                                } else {
                                    HStack {
                                        if let last = progress[book.id] { Text(last.pageLabel) }
                                        else if !book.isPDF { Text(L10n.text("共 %@ 页", String(book.entries.count))) }
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(book.bytes), countStyle: .file))
                                    }.font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .padding(16).background(WelcomePaper.card, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("seven-book")
                    if pinned(book) == nil {
                        Button { read(book, in: list, pin: true) } label: {
                            Image(systemName: "plus").frame(width: 44, height: 44)
                                .background(WelcomePaper.card, in: Circle())
                        }
                        .accessibilityLabel("加入书架").accessibilityIdentifier("archive-pin")
                    } else {
                        Image(systemName: "books.vertical.fill").frame(width: 44, height: 44)
                    }
                }
            }
            Button("重新输入密码") { catalogue = nil; editing = true; remember = false; failure = nil }
                .frame(minHeight: 44)
        }
    }

    private func read(_ book: SevenZipCatalogue.Book, in list: SevenZipCatalogue, pin: Bool = false) {
        guard operation == nil else { return }
        failure = nil
        let tracker = ArchiveProgress()
        meter = tracker
        activeBook = book
        issues[book.id] = nil
        operation = Task {
            defer {
                meter = nil
                operation = nil
                if selected == nil { activeBook = nil }
            }
            do {
                let result = try await list.read(book, isPrivate: isPrivate, progress: tracker)
                try Task.checkCancellation()
                guard let session = result.sessions.first else { throw SevenZipFailure.empty }
                var record = savedItem ?? pinned(book)
                if pin && record == nil {
                    record = try await store.pinArchive(source, book: book, pages: session.item.totalPages ?? 0)
                }
                try Task.checkCancellation()
                if let record, !isPrivate, remember, list.hasPassword {
                    remember = false
                    do {
                        try await list.remember(for: record.id)
                        hasSavedKey = savedItem != nil
                    } catch {
                        failure = error.localizedDescription
                        return
                    }
                }
                try Task.checkCancellation()
                activeShelfID = record?.id
                books = result
                selected = ReaderSession(item: session.item, source: session.source, content: session.content,
                    sourceURL: session.sourceURL, initialPageIndex: progress[book.id]?.pageIndex ?? record?.readingProgress?.pageIndex ?? 0,
                    isTemporary: true, embeddedPDF: session.embeddedPDF)
            } catch {
                guard !Task.isCancelled else { return }
                if savedItem != nil {
                    failure = error.localizedDescription
                    catalogue = nil
                    editing = true
                } else { issues[book.id] = error.localizedDescription }
            }
        }
    }

    private func unlock() {
        guard operation == nil, volumeCount != nil else { return }
        let input = source, key = password
        if key.isEmpty { remember = false }
        editing = false
        password = ""
        revealed = false
        failure = nil
        meter = ArchiveProgress()
        operation = Task {
            defer { if activeBook == nil { operation = nil; meter = nil } }
            do {
                let result = try await input.preview(password: key)
                try Task.checkCancellation()
                issues.removeAll()
                if let link = savedItem?.archiveLink {
                    guard let match = result.books.first(where: link.matches) else { throw SevenZipFailure.invalid }
                    operation = nil
                    read(match, in: result)
                } else { catalogue = result }
            } catch is CancellationError {} catch {
                guard !Task.isCancelled else { return }
                failure = (error as? SevenZipFailure)?.errorDescription
                    ?? (error as? ArchiveIndexError)?.errorDescription ?? SevenZipFailure.unlock.localizedDescription
                editing = true
            }
        }
    }

    private func cleanUp() {
        operation?.cancel()
        password = ""
        catalogue = nil
        releaseBook()
        progress.removeAll()
        issues.removeAll()
    }

    private func releaseBook() {
        if activeShelfID != nil { store.commitProgress() }
        activeShelfID = nil
        selected = nil
        activeBook = nil
        books?.directory?.clear()
        books = nil
    }

    private func close() {
        cleanUp()
        dismiss()
    }
}
