import CoreText
import SwiftUI

struct BookPage: Sendable, Equatable {
    let chapter: Int
    let start: Int
    let length: Int
}

enum TextPagination {
    static func styled(_ text: String, fontSize: CGFloat, night: Bool = false) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = fontSize * 0.4
        paragraph.paragraphSpacing = fontSize * 0.4
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: fontSize),
            .foregroundColor: night ? UIColor(red: 0.88, green: 0.85, blue: 0.79, alpha: 1) : UIColor(red: 0.17, green: 0.15, blue: 0.13, alpha: 1),
            .paragraphStyle: paragraph
        ])
    }

    static func pages(for book: BookText, size: CGSize, fontSize: CGFloat) throws -> [BookPage] {
        let path = CGPath(rect: CGRect(origin: .zero, size: size), transform: nil)
        var result: [BookPage] = []
        for (chapter, value) in book.chapters.enumerated() {
            try Task.checkCancellation()
            let string = styled(value.body, fontSize: fontSize)
            let setter = CTFramesetterCreateWithAttributedString(string)
            var start = 0
            while start < string.length {
                try Task.checkCancellation()
                let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), path, nil)
                let length = CTFrameGetVisibleStringRange(frame).length
                guard length > 0 else { throw BookText.Failure.invalidText }
                result.append(BookPage(chapter: chapter, start: start, length: length))
                start += length
            }
        }
        return result
    }
}

struct TextPageView: UIViewControllerRepresentable {
    let book: BookText
    var fontSize: CGFloat
    @Binding var index: Int
    @Binding var pageCount: Int
    @Binding var chapters: [ReaderChapter]
    let toggle: () -> Void
    let fullScreen: (Bool) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> TextPageController {
        TextPageController(book: book)
    }

    func updateUIViewController(_ controller: TextPageController, context: Context) {
        controller.onFullScreenChange = fullScreen
        controller.onToggle = toggle
        controller.onError = onError
        controller.onPage = { index = $0 }
        controller.onLayout = { count, position, entries in
            index = position
            pageCount = count
            chapters = entries
        }
        controller.show(index, fontSize: fontSize)
    }
}

struct ReaderChapter: Identifiable, Equatable {
    let title: String
    let page: Int
    var id: Int { page }
}

@MainActor
final class TextPageController: ReaderDocumentController {
    private let book: BookText
    private let paper = BookPaper()
    private var pages: [BookPage] = []
    private var current = 0
    private var fontSize: CGFloat = 20
    private var lastSize = CGSize.zero
    private var layoutTask: Task<Void, Never>?
    private let spinner = UIActivityIndicatorView(style: .medium)
    var onToggle: (() -> Void)?
    var onPage: ((Int) -> Void)?
    var onError: ((String) -> Void)?
    var onLayout: ((Int, Int, [ReaderChapter]) -> Void)?

    init(book: BookText) {
        self.book = book
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { @Sendable traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.105, green: 0.102, blue: 0.115, alpha: 1)
                : UIColor(red: 0.976, green: 0.958, blue: 0.913, alpha: 1)
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: TextPageController, _: UITraitCollection) in
            controller.render()
        }
        paper.backgroundColor = .clear
        paper.isAccessibilityElement = true
        view.addSubview(paper)
        spinner.color = .darkGray
        view.addSubview(spinner)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipe(_:)))
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.bounds.inset(by: view.safeAreaInsets)
        let width = min(720, safe.width - 44)
        let top = min(68, safe.height * 0.22)
        let bottom = min(108, safe.height * 0.34)
        let size = CGSize(width: floor(width), height: floor(safe.height - top - bottom))
        guard size.width > 60, size.height > 60 else { return }
        paper.frame = CGRect(x: safe.midX - size.width / 2, y: safe.minY + top, width: size.width, height: size.height)
        spinner.center = CGPoint(x: safe.midX, y: safe.midY)
        guard size != lastSize else { return }
        lastSize = size
        layoutTask?.cancel()
        spinner.startAnimating()
        let book = book, fontSize = fontSize
        layoutTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                try await Task.sleep(for: .milliseconds(90))
                return try TextPagination.pages(for: book, size: size, fontSize: fontSize)
            }
            do {
                let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard let self, !result.isEmpty else { return }
                var index = min(max(current, 0), result.count - 1)
                if pages.indices.contains(current) {
                    let anchor = pages[current]
                    index = result.lastIndex { $0.chapter == anchor.chapter && $0.start <= anchor.start } ?? index
                }
                pages = result
                current = index
                spinner.stopAnimating()
                let entries = result.enumerated().compactMap { i, page in
                    page.start == 0 ? ReaderChapter(title: book.chapters[page.chapter].title, page: i) : nil
                }
                onLayout?(pages.count, current, entries)
                if view.window != nil, !isFirstResponder { becomeFirstResponder() }
                render()
            } catch is CancellationError {} catch { self?.onError?(error.localizedDescription) }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        layoutTask?.cancel()
        lastSize = .zero
    }

    func show(_ index: Int, fontSize: CGFloat) {
        current = index
        if self.fontSize != fontSize {
            self.fontSize = fontSize
            lastSize = .zero
            view.setNeedsLayout()
        }
        render()
    }

    private func render() {
        guard pages.indices.contains(current) else { return }
        let page = pages[current]
        let text = (book.chapters[page.chapter].body as NSString).substring(with: NSRange(location: page.start, length: page.length))
        paper.string = TextPagination.styled(text, fontSize: fontSize, night: traitCollection.userInterfaceStyle == .dark)
        paper.accessibilityLabel = text
        paper.setNeedsDisplay()
    }

    override func turnPage(by delta: Int) {
        guard pages.indices.contains(current + delta) else { return }
        current += delta
        onPage?(current)
        render()
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: view)
        if ReaderChromeTapPolicy.shouldToggle(at: point, in: view.bounds) {
            onToggle?()
        } else { turnPage(by: point.x < view.bounds.midX ? -1 : 1) }
    }

    @objc private func swipe(_ gesture: UISwipeGestureRecognizer) {
        turnPage(by: gesture.direction == .left ? 1 : -1)
    }
}

private final class BookPaper: UIView {
    var string: NSAttributedString?
    override func draw(_ rect: CGRect) {
        guard let string, let context = UIGraphicsGetCurrentContext() else { return }
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let setter = CTFramesetterCreateWithAttributedString(string)
        let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: bounds, transform: nil), nil)
        CTFrameDraw(frame, context)
    }
}
