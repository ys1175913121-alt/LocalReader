import SwiftUI

struct SevenZipSelection: Identifiable {
    let id = UUID()
    let sets: [SevenZipSource]
    var otherFiles: ImportSelection? = nil
}

struct SevenZipChooser: View {
    let selection: SevenZipSelection
    let isPrivate: Bool
    let allowed: ([URL]) -> Bool
    let home: (() -> Void)?
    let importFiles: (ImportSelection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: SevenZipSource?

    var body: some View {
        if let chosen {
            SevenZipView(source: chosen, isPrivate: isPrivate, allowed: allowed, home: home,
                         back: { self.chosen = nil }).id(chosen.id)
        } else if selection.sets.count == 1, selection.otherFiles == nil, let set = selection.sets.first {
            SevenZipView(source: set, isPrivate: isPrivate, allowed: allowed, home: home)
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
                                }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 14))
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
            .preferredColorScheme(.light).foregroundStyle(WelcomePaper.ink).tint(WelcomePaper.ink)
        }
    }
}

struct SevenZipView: View {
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

    init(source: SevenZipSource, isPrivate: Bool, allowed: @escaping ([URL]) -> Bool,
         home: (() -> Void)?, back: (() -> Void)? = nil) {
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
                           onProgress: { progress[activeBook.id] = $0 },
                           onClose: releaseBook,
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
                                    Label("7Z", systemImage: "doc.zipper").font(.headline)
                                }
                                Spacer()
                                Button("关闭", action: close)
                                    .frame(minHeight: 44).accessibilityIdentifier("seven-close")
                            }
                            Text(source.first.lastPathComponent).font(.title2.bold())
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
                            Text(isPrivate ? LocalizedStringKey("隐私阅读仅使用内存。切到后台会关闭压缩包并清除进度。")
                                 : LocalizedStringKey("仅临时阅读，不保存密码。关闭压缩包后清除临时文件和进度。"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }.padding(24).frame(maxWidth: 540).frame(maxWidth: .infinity)
                    }
                }
                .preferredColorScheme(.light)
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
                editing = true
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
            .padding(.leading, 14).background(.white, in: RoundedRectangle(cornerRadius: 12))
            Text("无密码可留空").font(.footnote).foregroundStyle(.secondary)
            Button(action: unlock) {
                Label("查看目录", systemImage: "list.bullet")
                    .foregroundStyle(.white)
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
        }.padding(18).background(.white, in: RoundedRectangle(cornerRadius: 16))
    }

    private func contents(_ list: SevenZipCatalogue) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text("选择一本书，仅解压所选分册。").font(.subheadline).foregroundStyle(.secondary)
            ForEach(list.books) { book in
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
                    .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain).accessibilityIdentifier("seven-book")
            }
            Button("重新输入密码") { catalogue = nil; editing = true }
                .frame(minHeight: 44)
        }
    }

    private func read(_ book: SevenZipCatalogue.Book, in list: SevenZipCatalogue) {
        guard operation == nil else { return }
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
                books = result
                selected = ReaderSession(item: session.item, source: session.source, content: session.content,
                    sourceURL: session.sourceURL, initialPageIndex: progress[book.id]?.pageIndex ?? 0,
                    isTemporary: true, embeddedPDF: session.embeddedPDF)
            } catch {
                guard !Task.isCancelled else { return }
                issues[book.id] = error.localizedDescription
            }
        }
    }

    private func unlock() {
        guard operation == nil, volumeCount != nil else { return }
        let input = source, key = password
        editing = false
        password = ""
        revealed = false
        failure = nil
        meter = ArchiveProgress()
        operation = Task {
            defer { operation = nil; meter = nil }
            do {
                let result = try await input.preview(password: key)
                try Task.checkCancellation()
                catalogue = result
                issues.removeAll()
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
