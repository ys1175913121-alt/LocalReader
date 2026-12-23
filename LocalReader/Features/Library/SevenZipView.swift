import SwiftUI

struct SevenZipView: View {
    @State var source: SevenZipSource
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
    @State private var progress: [UUID: ReadingProgress] = [:]
    @State private var volumeCount: Int?
    @FocusState private var editing: Bool

    init(source: SevenZipSource, allowed: @escaping ([URL]) -> Bool, home: (() -> Void)?) {
        _source = State(initialValue: source)
        self.allowed = allowed
        self.home = home
    }

    var body: some View {
        Group {
            if let session = selected {
                ReaderView(session: session, loader: UnifiedImagePageLoader(archiveCache: nil),
                           onProgress: { progress[session.id] = $0 },
                           onClose: { selected = nil },
                           onReturnHome: home.map { action in { close(); action() } })
                    .id(session.id)
            } else {
                ZStack {
                    WelcomePaper().ignoresSafeArea()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            HStack {
                                Label("7Z", systemImage: "doc.zipper").font(.headline)
                                Spacer()
                                Button("关闭", action: close)
                                    .frame(minHeight: 44).accessibilityIdentifier("seven-close")
                            }
                            Text(source.first.lastPathComponent).font(.title2.bold())
                                .lineLimit(3).truncationMode(.middle)
                            if let books {
                                contents(books)
                            } else if operation != nil {
                                ProgressView("正在解压，请稍候…")
                                    .frame(maxWidth: .infinity).padding(.vertical, 36)
                            } else {
                                unlockForm
                            }
                            if let failure {
                                Text(failure).foregroundStyle(.red).font(.callout)
                            }
                            Text("仅临时阅读，不保存密码。关闭压缩包后清除临时文件和进度。")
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
                guard let folder = urls.first, allowed(urls),
                      let next = SevenZipSource.folder(folder, matching: source.first.lastPathComponent)
                else { return }
                failure = nil
                volumeCount = nil
                source = next
            }, onCancel: { picking = false })
        }
        .onDisappear { cleanUp() }
        .onChange(of: phase) { _, value in
            if value == .background && !picking { close() }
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
            Button(action: unlock) {
                Label("开始阅读", systemImage: "book")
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

    private func contents(_ list: SevenZipBooks) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(list.sessions) { book in
                Button {
                    selected = ReaderSession(item: book.item, source: book.source, content: book.content,
                                             sourceURL: book.sourceURL, initialPageIndex: progress[book.id]?.pageIndex ?? 0,
                                             isTemporary: true)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: book.content.isPDF ? "doc.richtext" : "photo.stack").font(.title2)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(book.item.displayName).multilineTextAlignment(.leading).font(.headline)
                            Text(progress[book.id]?.pageLabel ?? L10n.text("共 %@ 页", String(book.item.totalPages ?? 0)))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("seven-book")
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
        operation = Task {
            defer { operation = nil }
            do {
                let result = try await input.open(password: key)
                try Task.checkCancellation()
                books = result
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
        books?.directory.clear()
        books = nil
        selected = nil
        progress.removeAll()
    }

    private func close() {
        cleanUp()
        dismiss()
    }
}
