import PDFKit
import SwiftUI

struct PDFDocumentView: UIViewControllerRepresentable {
    let url: URL
    var embeddedPDF: Data? = nil
    var spread: Int = 1
    let initialPageIndex: Int
    @Binding var currentPageIndex: Int
    @Binding var pageCount: Int
    let onError: (String) -> Void
    let onToggleChrome: () -> Void
    let onFullScreenChange: (Bool) -> Void

    func makeUIViewController(context: Context) -> PDFReaderViewController {
        let controller = PDFReaderViewController(
            url: url, embeddedPDF: embeddedPDF,
            initialPageIndex: initialPageIndex
        )
        controller.onPageChange = { currentPageIndex = $0 }
        controller.onPageCount = { count in
            currentPageIndex = min(currentPageIndex, max(0, count - 1))
            pageCount = count
        }
        controller.onError = onError
        controller.onToggleChrome = onToggleChrome
        controller.onFullScreenChange = onFullScreenChange
        controller.setSpread(spread)
        return controller
    }

    func updateUIViewController(
        _ controller: PDFReaderViewController,
        context: Context
    ) {
        controller.onPageChange = { currentPageIndex = $0 }
        controller.onPageCount = { count in
            currentPageIndex = min(currentPageIndex, max(0, count - 1))
            pageCount = count
        }
        controller.onError = onError
        controller.onToggleChrome = onToggleChrome
        controller.onFullScreenChange = onFullScreenChange
        controller.setSpread(spread)
        controller.setCurrentPage(currentPageIndex, animated: false)
    }
}

@MainActor
final class PDFReaderViewController: ReaderDocumentController, UIGestureRecognizerDelegate {
    private let url: URL
    private let embeddedPDF: Data?
    private let initialPageIndex: Int
    private let pdfView = PDFView()
    private var spread = 1
    private var document: PDFDocument?
    private var startedSecurityScope = false
    private var hasLoadedDocument = false

    var onPageChange: ((Int) -> Void)?
    var onPageCount: ((Int) -> Void)?
    var onError: ((String) -> Void)?
    var onToggleChrome: (() -> Void)?

    init(url: URL, embeddedPDF: Data? = nil, initialPageIndex: Int) {
        self.embeddedPDF = embeddedPDF
        self.url = url
        self.initialPageIndex = initialPageIndex
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        pdfView.backgroundColor = .black
        pdfView.autoScales = true
        pdfView.displaysAsBook = false
        pdfView.displayMode = spread == 2 ? .twoUp : .singlePage
        pdfView.displayDirection = .horizontal
        pdfView.usePageViewController(false)
        pdfView.pageShadowsEnabled = false
        view.addSubview(pdfView)
        NSLayoutConstraint.activate([
            pdfView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pdfView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pdfView.topAnchor.constraint(equalTo: view.topAnchor),
            pdfView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(didTapPDF(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        pdfView.addGestureRecognizer(tap)

        let opened: PDFDocument?
        if let embeddedPDF {
            opened = PDFDocument(data: embeddedPDF)
        } else {
            startedSecurityScope = url.startAccessingSecurityScopedResource()
            opened = PDFDocument(url: url)
        }
        guard let document = opened, !document.isLocked, document.pageCount > 0 else {
            Task { @MainActor [weak self] in
                self?.onError?(L10n.text("请确认文件完整、未加密且仍可访问。"))
            }
            return
        }

        self.document = document
        hasLoadedDocument = true
        pdfView.document = document
        setCurrentPage(initialPageIndex, animated: false)
        Task { @MainActor [weak self] in
            self?.onPageCount?(document.pageCount)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(pageDidChange),
            name: Notification.Name.PDFViewPageChanged,
            object: pdfView
        )
    }

    deinit {
        if startedSecurityScope {
            url.stopAccessingSecurityScopedResource()
        }
    }

    func setSpread(_ value: Int) {
        guard spread != value else { return }
        spread = value
        guard isViewLoaded else { return }
        pdfView.displayMode = value == 2 ? .twoUp : .singlePage
        pdfView.autoScales = true
    }

    func setCurrentPage(_ pageIndex: Int, animated: Bool) {
        guard hasLoadedDocument, let document else { return }
        let clampedIndex = min(max(pageIndex, 0), max(document.pageCount - 1, 0))
        guard let page = document.page(at: clampedIndex - clampedIndex % spread) else { return }
        guard pdfView.currentPage !== page else { return }
        pdfView.go(to: page)
        if animated {
            pdfView.layoutIfNeeded()
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func pageDidChange() {
        guard let document, let page = pdfView.currentPage else { return }
        let index = document.index(for: page)
        guard index < document.pageCount else { return }
        Task { @MainActor [weak self] in
            guard self?.pdfView.currentPage === page else { return }
            guard let self else { return }
            self.onPageChange?(index - index % self.spread)
        }
    }

    @objc private func didTapPDF(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: pdfView)
        if let page = pdfView.page(for: location, nearest: false),
           page.annotation(at: pdfView.convert(location, to: page)) != nil { return }
        if ReaderChromeTapPolicy.shouldToggle(at: location, in: pdfView.bounds) {
            onToggleChrome?()
        } else if pdfView.scaleFactor <= pdfView.scaleFactorForSizeToFit * 1.01 {
            turnPage(by: location.x < pdfView.bounds.midX ? -1 : 1)
        }
    }

    override func turnPage(by delta: Int) {
        guard let document, let page = pdfView.currentPage else { return }
        let index = document.index(for: page)
        guard index < document.pageCount else { return }
        let target = (index / spread + delta) * spread
        guard (0..<document.pageCount).contains(target) else { return }
        setCurrentPage(target, animated: false)
        onPageChange?(target)
    }
}
