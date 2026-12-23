import SwiftUI

/// The same page state drives the document, navigation controls and saved position.
struct ReaderView: View {
    let session: ReaderSession
    let loader: any ImagePageLoading
    let onProgress: (ReadingProgress) -> Void
    let onClose: () -> Void
    let onReturnHome: (() -> Void)?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var paperScheme
    @State private var currentPageIndex: Int
    @State private var pageCount: Int
    @State private var chapters: [ReaderChapter]
    @AppStorage("reader.textSize") private var textSize = 20.0
    @State private var showsChrome = true
    @State private var isFullScreen = false
    @State private var hoveringAtTop = false
    @State private var autoPageTurnEnabled = false
    @State private var documentError: String?
    @State private var showsJump = false
    @State private var jumpText = ""
    @State private var isScrubbing = false
    @AppStorage("reader.pageMode") private var pageMode = ReaderPageMode.automatic
    @AppStorage("reader.pdfPageMode") private var pdfMode = ReaderPageMode.automatic
    @AppStorage("reader.scrollDirection") private var direction = ReaderScrollDirection.automatic
    @AppStorage("reader.autoPageTurnInterval") private var interval = 5.0

    init(
        session: ReaderSession,
        loader: any ImagePageLoading,
        onProgress: @escaping (ReadingProgress) -> Void,
        onClose: @escaping () -> Void,
        onReturnHome: (() -> Void)? = nil
    ) {
        self.session = session
        self.loader = loader
        self.onProgress = onProgress
        self.onClose = onClose
        self.onReturnHome = onReturnHome
        _currentPageIndex = State(initialValue: session.initialPageIndex)
        _pageCount = State(initialValue: session.content.imageManifest?.pages.count ?? 0)
        _chapters = State(initialValue: session.content.imageManifest?.chapters ?? [])
    }

    private var isPDF: Bool { session.content.isPDF }
    private var activeMode: ReaderPageMode { isPDF ? pdfMode : pageMode }
    private var rtl: Bool { !isPDF && !isText && direction == .rightToLeft }
    private var isText: Bool { session.content.book != nil }
    private var prefix: String { isPDF ? "pdf" : isText ? "text" : "reader" }
    private var progress: ReadingProgress? {
        ReadingProgress(pageIndex: currentPageIndex, pageCount: pageCount)
    }

    var body: some View {
        GeometryReader { geometry in
            let spread = isText ? 1 : ReaderLayoutPolicy.pagesPerSpread(
                containerSize: geometry.size,
                idiom: UIDevice.current.userInterfaceIdiom,
                mode: activeMode
            )
            let pages = ReaderPagination(pageCount: pageCount, pagesPerSpread: spread)
            let position = pages.spreadIndex(containingPage: currentPageIndex)
            let canAdvance = position + 1 < pages.spreadCount
            ZStack {
                if isText {
                    document(spread: 1).environment(\.colorScheme, paperScheme)
                } else {
                    document(spread: spread).ignoresSafeArea()
                }
                if let documentError {
                    ContentUnavailableView {
                        Label(isText ? L10n.text("无法打开文字书") : L10n.text("无法打开 PDF"), systemImage: "doc.richtext")
                    } description: {
                        Text(documentError)
                    } actions: {
                        Button("返回书架", action: onClose).buttonStyle(.bordered)
                    }
                    .accessibilityIdentifier("pdf-reader-error")
                } else {
                    VStack(spacing: 0) {
                        if showsChrome || (isFullScreen && hoveringAtTop) {
                            header
                                .padding(.top, isFullScreen ? ReaderTopBar.topInset : 0)
                                .transition(.opacity)
                        }
                        Spacer(minLength: 0)
                        if showsChrome, let progress {
                            controls(pages: pages, position: position, progress: progress)
                                .transition(.opacity)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #if targetEnvironment(macCatalyst)
            .onContinuousHover { phase in
                guard isFullScreen else { return }
                let visible: Bool
                switch phase {
                case .active(let point): visible = ReaderTopBar.isVisible(at: point.y, alreadyVisible: hoveringAtTop)
                case .ended: visible = false
                }
                if visible != hoveringAtTop {
                    withAnimation(.easeOut(duration: 0.14)) { hoveringAtTop = visible }
                }
            }
            #endif
            .onChange(of: isScrubbing ? nil : progress, initial: true) { _, value in
                guard let value else { return }
                // The final spread can end with a right-hand page.
                let final = !canAdvance && spread == 2
                onProgress(final ? ReadingProgress(pageIndex: pageCount - 1, pageCount: pageCount) ?? value : value)
            }
            .onChange(of: canAdvance) { _, enabled in
                if !enabled { autoPageTurnEnabled = false }
            }
            .task(id: TimerState(
                running: autoPageTurnEnabled && canAdvance && scenePhase == .active && !isScrubbing,
                interval: interval, page: currentPageIndex, spread: spread
            )) {
                guard autoPageTurnEnabled, canAdvance, scenePhase == .active, !isScrubbing else { return }
                do {
                    try await Task.sleep(for: .seconds(max(interval, 1)))
                    try Task.checkCancellation()
                    currentPageIndex = pages.leadingPageIndex(forSpread: position + 1)
                } catch {}
            }
        }
        .background(Color.black.ignoresSafeArea())
        // Scope dark chrome to the reader so the enclosing archive keeps its own paper.
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .foregroundStyle(.white)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isPDF ? "pdf-page-reader" : isText ? "text-page-reader" : "image-page-reader")
        .statusBarHidden(!showsChrome)
        .alert("跳转到第几页？", isPresented: $showsJump) {
            TextField(L10n.text("1 至 %@", String(pageCount)), text: $jumpText).keyboardType(.numberPad)
            Button("跳转") {
                if let number = Int(jumpText), (1...pageCount).contains(number) {
                    currentPageIndex = number - 1
                }
            }
            .disabled(!(1...max(pageCount, 1)).contains(Int(jumpText) ?? 0))
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder private func document(spread: Int) -> some View {
        if let book = session.content.book {
            TextPageView(book: book, fontSize: textSize, index: $currentPageIndex,
                         pageCount: $pageCount, chapters: $chapters, toggle: toggleChrome,
                         fullScreen: fullScreenChanged, onError: { documentError = $0 })
        } else if isPDF {
            PDFDocumentView(
                url: session.sourceURL, embeddedPDF: session.embeddedPDF, spread: spread, initialPageIndex: session.initialPageIndex,
                currentPageIndex: $currentPageIndex, pageCount: $pageCount,
                onError: { documentError = $0 }, onToggleChrome: toggleChrome,
                onFullScreenChange: fullScreenChanged
            )
        } else {
            ImagePageCollectionView(
                session: session, loader: loader, currentPageIndex: $currentPageIndex,
                pageMode: pageMode, scrollDirection: direction, onToggleChrome: toggleChrome,
                onFullScreenChange: fullScreenChanged
            )
        }
    }

    private func fullScreenChanged(_ fullScreen: Bool) {
        guard isFullScreen != fullScreen else { return }
        isFullScreen = fullScreen
        hoveringAtTop = false
        showsChrome = !fullScreen
    }

    private func toggleChrome() {
        withAnimation(.easeInOut(duration: 0.18)) { showsChrome.toggle() }
    }

    private var header: some View {
        HStack(spacing: 4) {
            if isFullScreen {
                Button(action: onReturnHome ?? onClose) {
                    Label(onReturnHome == nil ? L10n.text("返回书架") : L10n.text("返回书桌"),
                          systemImage: "arrow.left")
                        .labelStyle(.titleAndIcon)
                        .font(.headline)
                        .fixedSize()
                        .padding(.horizontal, 16)
                        .frame(minHeight: 40)
                        .foregroundStyle(.black)
                        .background(.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("reader-return-home")
                .padding(.trailing, 10)
            } else {
                Button(action: onClose) { icon("chevron.backward") }
                    .accessibilityLabel("关闭阅读器")
                    .accessibilityIdentifier(isPDF ? "close-pdf-reader" : isText ? "close-text-reader" : "close-image-page-reader")
            }
            Text(session.item.displayName)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 4)
            if chapters.count > 1 {
                Menu {
                    ForEach(chapters) { chapter in
                        Button(chapter.title) { currentPageIndex = chapter.page }
                    }
                } label: { icon("list.bullet") }
                .accessibilityLabel("章节目录")
                .accessibilityIdentifier("reader-chapters")
            }
            if isText {
                Menu {
                    ForEach([16, 18, 20, 22, 24, 28], id: \.self) { size in
                        Button(L10n.text("%@ 号", String(size)), systemImage: textSize == Double(size) ? "checkmark" : "textformat.size") {
                            textSize = Double(size)
                        }
                    }
                } label: { icon("textformat.size") }
                .accessibilityLabel("正文字号")
            } else {
                Menu {
                    ForEach(ReaderPageMode.allCases) { mode in
                        Button(mode.title, systemImage: mode == activeMode ? "checkmark" : mode.symbolName) {
                            if isPDF { pdfMode = mode } else { pageMode = mode }
                        }
                    }
                } label: { icon(activeMode == .automatic ? "book" : activeMode.symbolName) }
                .accessibilityLabel(L10n.text("页面模式：%@", activeMode.title))
                .accessibilityIdentifier("reader-page-mode-menu")

            }
            if !isPDF && !isText {
                Menu {
                    ForEach(ReaderScrollDirection.allCases) { option in
                        Button(option.title, systemImage: option == direction ? "checkmark" : option.symbolName) {
                            direction = option
                        }
                    }
                } label: { icon(direction == .automatic ? "arrow.up.and.down.and.arrow.left.and.right" : direction.symbolName) }
                .accessibilityLabel(L10n.text("翻页方向：%@", direction.title))
                .accessibilityIdentifier("reader-scroll-direction-menu")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(minHeight: isFullScreen ? ReaderTopBar.height : nil)
        .background(.ultraThinMaterial)
    }

    private func controls(pages: ReaderPagination, position: Int, progress: ReadingProgress) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    currentPageIndex = pages.leadingPageIndex(forSpread: position - 1)
                } label: { icon(rtl ? "chevron.right" : "chevron.left") }
                .disabled(position == 0)
                .accessibilityLabel("上一页")
                .accessibilityIdentifier("\(prefix)-previous-page")
                Slider(value: Binding(
                    get: { Double(progress.pageIndex + 1) },
                    set: { currentPageIndex = pages.clampedPageIndex(Int($0.rounded()) - 1) }
                ), in: 1...Double(max(pageCount, 2)), step: 1, onEditingChanged: { isScrubbing = $0 })
                .disabled(pageCount <= 1)
                .accessibilityLabel("快速翻页")
                .accessibilityValue(progress.pageLabel)
                .accessibilityIdentifier("\(prefix)-page-slider")
                Button {
                    currentPageIndex = pages.leadingPageIndex(forSpread: position + 1)
                } label: { icon(rtl ? "chevron.left" : "chevron.right") }
                .disabled(position + 1 >= pages.spreadCount)
                .accessibilityLabel("下一页")
                .accessibilityIdentifier("\(prefix)-next-page")
            }
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            HStack(spacing: 4) {
                Text(progress.pageLabel)
                    .font(.subheadline.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier("\(prefix)-page-number")
                Button {
                    autoPageTurnEnabled = false
                    jumpText = ""
                    showsJump = true
                } label: { icon("number") }
                .disabled(pageCount <= 1)
                .accessibilityLabel("输入页码")
                .accessibilityIdentifier("\(prefix)-jump")
                Spacer(minLength: 0)
                Menu {
                    ForEach([3.0, 5.0, 10.0, 15.0], id: \.self) { seconds in
                        Button(L10n.text("每 %@ 秒", String(Int(seconds))), systemImage: interval == seconds ? "checkmark" : "timer") {
                            interval = seconds
                        }
                    }
                } label: {
                    Label(L10n.text("%@ 秒", String(Int(interval))), systemImage: "timer")
                        .font(.subheadline.monospacedDigit())
                        .frame(minHeight: 44)
                }
                .accessibilityLabel(L10n.text("自动翻页间隔：%@ 秒", String(Int(interval))))
                .accessibilityIdentifier("\(prefix)-auto-page-interval-menu")
                Button { autoPageTurnEnabled.toggle() } label: {
                    icon(autoPageTurnEnabled ? "pause.fill" : "play.fill")
                }
                .disabled(position + 1 >= pages.spreadCount)
                .accessibilityLabel(autoPageTurnEnabled ? L10n.text("停止自动翻页") : L10n.text("开始自动翻页"))
                .accessibilityIdentifier("\(prefix)-auto-page-toggle")
            }
            .padding(.leading, 12)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private struct TimerState: Equatable {
        let running: Bool
        let interval: Double
        let page: Int
        let spread: Int
    }
}

// Leave room for the Mac window controls and keep the bar visible as the
// pointer moves from the upper edge down onto the button.
enum ReaderTopBar {
    static let topInset: CGFloat = 48
    static let height: CGFloat = 56

    static func isVisible(at y: CGFloat, alreadyVisible: Bool) -> Bool {
        y <= topInset + height + (alreadyVisible ? 20 : 0)
    }
}

/// Keep shortcuts in the reader's responder chain, including while its controls are hidden.
@MainActor
class ReaderDocumentController: UIViewController {
    var onFullScreenChange: ((Bool) -> Void)?

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        #if targetEnvironment(macCatalyst)
        if let titlebar = view.window?.windowScene?.titlebar {
            previousAutoHide = titlebar.autoHidesToolbarInFullScreen
            titlebar.autoHidesToolbarInFullScreen = true
        }
        updateFullScreen()
        #endif
    }

    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow].map { key in
            let command = UIKeyCommand(input: key, modifierFlags: [], action: #selector(didPressArrow(_:)))
            command.wantsPriorityOverSystemBehavior = true
            command.allowsAutomaticMirroring = false
            return command
        }
    }

    @objc private func didPressArrow(_ command: UIKeyCommand) {
        guard viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        turnPage(by: command.input == UIKeyCommand.inputLeftArrow ? -1 : 1)
    }

    func turnPage(by delta: Int) {}

    #if targetEnvironment(macCatalyst)
    private var previousAutoHide: Bool?
    private var restoreWindowTitle: (() -> Void)?
    private var lastFullScreen: Bool?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateFullScreen()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.updateFullScreen() }
    }

    private func updateFullScreen() {
        guard let scene = view.window?.windowScene, lastFullScreen != scene.isFullScreen else { return }
        lastFullScreen = scene.isFullScreen
        Task { @MainActor [weak self] in
            guard let self, let lastFullScreen else { return }
            if lastFullScreen, restoreWindowTitle == nil, let titlebar = view.window?.windowScene?.titlebar {
                let visibility = titlebar.titleVisibility
                let toolbar = titlebar.toolbar
                restoreWindowTitle = { [weak titlebar] in
                    titlebar?.titleVisibility = visibility
                    titlebar?.toolbar = toolbar
                }
                titlebar.titleVisibility = .hidden
                titlebar.toolbar = nil
            } else if !lastFullScreen {
                restoreWindowTitle?()
                restoreWindowTitle = nil
            }
            onFullScreenChange?(lastFullScreen)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        restoreWindowTitle?()
        restoreWindowTitle = nil
        lastFullScreen = nil
        if let previousAutoHide {
            view.window?.windowScene?.titlebar?.autoHidesToolbarInFullScreen = previousAutoHide
        }
        previousAutoHide = nil
    }
    #endif
}
