import SwiftUI
import UIKit

struct ReaderPagination: Equatable {
    let pageCount: Int
    let pagesPerSpread: Int

    init(pageCount: Int, pagesPerSpread: Int) {
        self.pageCount = max(pageCount, 0)
        self.pagesPerSpread = min(max(pagesPerSpread, 1), 2)
    }

    var spreadCount: Int {
        guard pageCount > 0 else { return 0 }
        return (pageCount + pagesPerSpread - 1) / pagesPerSpread
    }

    // The same transform converts both physical positions and logical indices.
    func mappedSpread(_ index: Int, reversed: Bool) -> Int {
        reversed ? max(0, spreadCount - 1 - index) : index
    }

    func clampedPageIndex(_ pageIndex: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        return min(max(pageIndex, 0), pageCount - 1)
    }

    func spreadIndex(containingPage pageIndex: Int) -> Int {
        guard spreadCount > 0 else { return 0 }
        return min(clampedPageIndex(pageIndex) / pagesPerSpread, spreadCount - 1)
    }

    func leadingPageIndex(forSpread spreadIndex: Int) -> Int {
        guard spreadCount > 0 else { return 0 }
        let clampedSpread = min(max(spreadIndex, 0), spreadCount - 1)
        return clampedPageIndex(clampedSpread * pagesPerSpread)
    }

    func pageIndices(forSpread spreadIndex: Int) -> [Int] {
        guard spreadCount > 0 else { return [] }
        let first = leadingPageIndex(forSpread: spreadIndex)
        return (first..<min(first + pagesPerSpread, pageCount)).map { $0 }
    }

    func nextSpreadIndex(from spreadIndex: Int) -> Int? {
        guard spreadCount > 0, spreadIndex >= 0 else { return nil }
        guard spreadIndex < spreadCount - 1 else { return nil }
        return spreadIndex + 1
    }

    func previousSpreadIndex(from spreadIndex: Int) -> Int? {
        guard spreadCount > 0, spreadIndex >= 0, spreadIndex < spreadCount else {
            return nil
        }
        return max(spreadIndex - 1, 0)
    }
}

enum ReaderLayoutPolicy {
    enum Spine { case left, right }

    /// Each page has its own zoom viewport. Keep the unused width outside the book.
    static func pageViewport(in bounds: CGRect, image: CGSize?, spine: Spine?) -> CGRect {
        guard let spine, let image, image.width > 0, image.height > 0,
              bounds.width > 0, bounds.height > 0 else { return bounds }
        let width = min(bounds.width, bounds.height * image.width / image.height)
        return CGRect(
            x: spine == .left ? bounds.minX : bounds.maxX - width,
            y: bounds.minY, width: width, height: bounds.height
        )
    }

    static func pagesPerSpread(
        containerSize: CGSize,
        idiom: UIUserInterfaceIdiom,
        mode: ReaderPageMode = .automatic
    ) -> Int {
        switch mode {
        case .single:
            return 1
        case .double:
            return 2
        case .automatic:
            return (idiom == .pad || idiom == .mac) && containerSize.width > containerSize.height ? 2 : 1
        }
    }

    static func scrollDirection(
        containerSize: CGSize,
        idiom: UIUserInterfaceIdiom,
        mode: ReaderScrollDirection = .automatic
    ) -> ReaderScrollDirection {
        switch mode {
        case .automatic:
            return containerSize.width > containerSize.height ? .horizontal : .vertical
        case .rightToLeft:
            return .horizontal
        case .horizontal, .vertical:
            return mode
        }
    }
}

enum ReaderChromeTapPolicy {
    static func shouldToggle(at location: CGPoint, in visibleBounds: CGRect) -> Bool {
        guard visibleBounds.width > 0 else { return false }
        let centerRange = (
            visibleBounds.minX + visibleBounds.width * 0.3
        )...(
            visibleBounds.minX + visibleBounds.width * 0.7
        )
        return centerRange.contains(location.x)
    }

    @MainActor
    static func shouldReceive(touchView: UIView?) -> Bool {
        var view = touchView
        while let current = view {
            if current is UIControl {
                return false
            }
            view = current.superview
        }
        return true
    }
}

struct ImagePageCollectionView: UIViewControllerRepresentable {
    let session: ReaderSession
    let loader: any ImagePageLoading
    @Binding var currentPageIndex: Int
    let pageMode: ReaderPageMode
    let scrollDirection: ReaderScrollDirection
    let onToggleChrome: () -> Void
    let onFullScreenChange: (Bool) -> Void

    func makeUIViewController(context: Context) -> ImagePageCollectionViewController {
        let controller = ImagePageCollectionViewController(
            session: session,
            loader: loader
        )
        controller.setPageMode(pageMode)
        controller.setScrollDirection(scrollDirection)
        controller.onPageChange = { currentPageIndex = $0 }
        controller.onToggleChrome = onToggleChrome
        controller.onFullScreenChange = onFullScreenChange
        return controller
    }

    func updateUIViewController(
        _ controller: ImagePageCollectionViewController,
        context: Context
    ) {
        controller.onPageChange = { currentPageIndex = $0 }
        controller.onToggleChrome = onToggleChrome
        controller.onFullScreenChange = onFullScreenChange
        controller.setPageMode(pageMode)
        controller.setScrollDirection(scrollDirection)
        controller.setCurrentPage(currentPageIndex, animated: false)
    }
}

@MainActor
final class ImagePageCollectionViewController: ReaderDocumentController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UIGestureRecognizerDelegate
{
    private let session: ReaderSession
    private let loader: any ImagePageLoading
    private let layout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(
        frame: .zero,
        collectionViewLayout: layout
    )
    private var currentPageIndex: Int
    private var pageMode: ReaderPageMode = .automatic
    private var scrollDirectionMode: ReaderScrollDirection = .automatic
    private var resolvedScrollDirection: UICollectionView.ScrollDirection = .horizontal
    private var pagesPerSpread = 1
    private var lastLayoutSize = CGSize.zero
    private var positionedInitialPage = false
    private var reversed: Bool { scrollDirectionMode == .rightToLeft }

    var onPageChange: ((Int) -> Void)?
    var onToggleChrome: (() -> Void)?

    init(session: ReaderSession, loader: any ImagePageLoading) {
        self.session = session
        self.loader = loader
        currentPageIndex = session.initialPageIndex
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        layout.sectionInset = .zero

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .black
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isPagingEnabled = true
        collectionView.decelerationRate = .fast
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.register(
            ImagePageSpreadCell.self,
            forCellWithReuseIdentifier: ImagePageSpreadCell.reuseIdentifier
        )
        let centerTap = UITapGestureRecognizer(target: self, action: #selector(didTapReader(_:)))
        centerTap.cancelsTouchesInView = false
        centerTap.delegate = self
        let zoomTap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        zoomTap.numberOfTapsRequired = 2
        zoomTap.cancelsTouchesInView = false
        zoomTap.delegate = self
        centerTap.require(toFail: zoomTap)
        collectionView.addGestureRecognizer(zoomTap)
        collectionView.addGestureRecognizer(centerTap)
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = collectionView.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let newPagesPerSpread = ReaderLayoutPolicy.pagesPerSpread(
            containerSize: size,
            idiom: traitCollection.userInterfaceIdiom,
            mode: pageMode
        )
        let newScrollDirection = ReaderLayoutPolicy.scrollDirection(
            containerSize: size,
            idiom: traitCollection.userInterfaceIdiom,
            mode: scrollDirectionMode
        ) == .horizontal ? UICollectionView.ScrollDirection.horizontal : .vertical
        let spreadChanged = newPagesPerSpread != pagesPerSpread
        let directionChanged = newScrollDirection != resolvedScrollDirection
        guard size != lastLayoutSize || spreadChanged || directionChanged || !positionedInitialPage else {
            return
        }

        // The layout and paging offset must use the same viewport during live resizing.
        lastLayoutSize = size
        layout.itemSize = size
        if spreadChanged || directionChanged {
            pagesPerSpread = newPagesPerSpread
            resolvedScrollDirection = newScrollDirection
            layout.scrollDirection = newScrollDirection
            collectionView.reloadData()
        }
        layout.invalidateLayout()
        collectionView.layoutIfNeeded()
        let pagination = pagination
        collectionView.setContentOffset(
            contentOffset(
                forSpread: pagination.spreadIndex(containingPage: currentPageIndex)
            ),
            animated: false
        )
        positionedInitialPage = true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        pagination.spreadCount
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ImagePageSpreadCell.reuseIdentifier,
            for: indexPath
        ) as? ImagePageSpreadCell else {
            return UICollectionViewCell()
        }
        let logical = pagination.mappedSpread(indexPath.item, reversed: reversed)
        var pages = pagination.pageIndices(forSpread: logical).map {
            session.manifest.pages[$0]
        }
        if reversed { pages.reverse() }
        cell.configure(
            rootURL: session.sourceURL,
            pages: pages,
            loader: loader
        )
        return cell
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        updateCurrentPage()
    }

    func scrollViewDidEndDragging(
        _ scrollView: UIScrollView,
        willDecelerate decelerate: Bool
    ) {
        if !decelerate {
            updateCurrentPage()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        updateCurrentPage()
    }

    func setPageMode(_ mode: ReaderPageMode) {
        guard pageMode != mode else { return }
        pageMode = mode
        positionedInitialPage = false
        lastLayoutSize = .zero
        collectionView.reloadData()
        view.setNeedsLayout()
    }

    func setScrollDirection(_ mode: ReaderScrollDirection) {
        guard scrollDirectionMode != mode else { return }
        let wasReversed = reversed
        scrollDirectionMode = mode
        if wasReversed != reversed && isViewLoaded { collectionView.reloadData() }
        positionedInitialPage = false
        lastLayoutSize = .zero
        view.setNeedsLayout()
    }

    private func updateCurrentPage() {
        let axisLength = resolvedScrollDirection == .horizontal
            ? collectionView.bounds.width
            : collectionView.bounds.height
        guard axisLength > 0 else { return }
        let axisOffset = resolvedScrollDirection == .horizontal
            ? collectionView.contentOffset.x
            : collectionView.contentOffset.y
        let spreadIndex = min(
            max(Int(round(axisOffset / axisLength)), 0),
            max(pagination.spreadCount - 1, 0)
        )
        let pageIndex = pagination.leadingPageIndex(forSpread: pagination.mappedSpread(spreadIndex, reversed: reversed))
        guard pageIndex != currentPageIndex else { return }
        currentPageIndex = pageIndex
        onPageChange?(pageIndex)
    }

    func setCurrentPage(_ pageIndex: Int, animated: Bool) {
        let targetPage = pagination.clampedPageIndex(pageIndex)
        currentPageIndex = targetPage
        guard positionedInitialPage else { return }
        let targetOffset = contentOffset(
            forSpread: pagination.spreadIndex(containingPage: targetPage)
        )
        let currentAxisOffset = resolvedScrollDirection == .horizontal
            ? collectionView.contentOffset.x
            : collectionView.contentOffset.y
        let targetAxisOffset = resolvedScrollDirection == .horizontal
            ? targetOffset.x
            : targetOffset.y
        guard abs(currentAxisOffset - targetAxisOffset) > 0.5 else { return }
        collectionView.setContentOffset(targetOffset, animated: animated)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldReceive touch: UITouch
    ) -> Bool {
        if let tap = gestureRecognizer as? UITapGestureRecognizer, tap.numberOfTapsRequired == 2 {
            return ReaderChromeTapPolicy.shouldReceive(touchView: touch.view)
        }
        if !ReaderChromeTapPolicy.shouldToggle(at: touch.location(in: collectionView), in: collectionView.bounds) {
            var ancestor = touch.view
            while let view = ancestor, view !== collectionView {
                if let scroll = view as? UIScrollView, scroll.zoomScale > scroll.minimumZoomScale {
                    return false
                }
                ancestor = view.superview
            }
        }
        return ReaderChromeTapPolicy.shouldReceive(touchView: touch.view)
    }

    private var pagination: ReaderPagination {
        ReaderPagination(
            pageCount: session.manifest.pages.count,
            pagesPerSpread: pagesPerSpread
        )
    }

    private func contentOffset(forSpread spreadIndex: Int) -> CGPoint {
        let axisLength = resolvedScrollDirection == .horizontal
            ? collectionView.bounds.width
            : collectionView.bounds.height
        let value = CGFloat(pagination.mappedSpread(spreadIndex, reversed: reversed)) * axisLength
        if resolvedScrollDirection == .horizontal {
            return CGPoint(x: value, y: 0)
        }
        return CGPoint(x: 0, y: value)
    }

    @objc private func doubleTap(_ gesture: UITapGestureRecognizer) {
        var hit = collectionView.hitTest(gesture.location(in: collectionView), with: nil)
        while let view = hit {
            if let cell = view as? ZoomableImagePageCell {
                cell.toggleZoom(at: gesture.location(in: cell))
                return
            }
            hit = view.superview
        }
    }

    @objc private func didTapReader(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: collectionView)
        let bounds = collectionView.bounds
        if ReaderChromeTapPolicy.shouldToggle(at: location, in: bounds) {
            onToggleChrome?()
            return
        }
        guard !collectionView.isDecelerating, !collectionView.isDragging else { return }
        turnPage(by: location.x < bounds.midX ? -1 : 1)
    }

    override func turnPage(by delta: Int) {
        let position = pagination.spreadIndex(containingPage: currentPageIndex)
        let target = position + (reversed ? -delta : delta)
        guard (0..<pagination.spreadCount).contains(target) else { return }
        onPageChange?(pagination.leadingPageIndex(forSpread: target))
    }
}

@MainActor
final class ImagePageSpreadCell: UICollectionViewCell {
    static let reuseIdentifier = "ImagePageSpreadCell"

    private let leadingPage = ZoomableImagePageCell(frame: .zero)
    private let trailingPage = ZoomableImagePageCell(frame: .zero)
    private var visiblePageCount = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        contentView.backgroundColor = .black
        contentView.addSubview(leadingPage)
        contentView.addSubview(trailingPage)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if visiblePageCount == 2 {
            let width = contentView.bounds.width / 2
            leadingPage.frame = CGRect(
                x: 0,
                y: 0,
                width: width,
                height: contentView.bounds.height
            )
            trailingPage.frame = CGRect(
                x: width,
                y: 0,
                width: contentView.bounds.width - width,
                height: contentView.bounds.height
            )
        } else {
            leadingPage.frame = contentView.bounds
            trailingPage.frame = .zero
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        visiblePageCount = 0
        leadingPage.clear()
        trailingPage.clear()
    }

    func configure(
        rootURL: URL,
        pages: [PageRecord],
        loader: any ImagePageLoading
    ) {
        leadingPage.clear()
        trailingPage.clear()
        visiblePageCount = min(pages.count, 2)
        leadingPage.spine = visiblePageCount == 2 ? .right : nil
        trailingPage.spine = .left
        if let page = pages.first {
            leadingPage.configure(rootURL: rootURL, page: page, loader: loader)
        }
        if pages.count > 1 {
            trailingPage.configure(rootURL: rootURL, page: pages[1], loader: loader)
        }
        trailingPage.isHidden = visiblePageCount < 2
        setNeedsLayout()
    }
}

@MainActor
final class ZoomableImagePageCell: UICollectionViewCell, UIScrollViewDelegate {
    static let reuseIdentifier = "ZoomableImagePageCell"

    var spine: ReaderLayoutPolicy.Spine?
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let progressView = UIActivityIndicatorView(style: .large)
    private let errorLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let errorStack = UIStackView()

    private var rootURL: URL?
    private var page: PageRecord?
    private var loader: (any ImagePageLoading)?
    private var loadTask: Task<Void, Never>?
    private var loadToken = UUID()
    private var lastRequestedPixelSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        contentView.backgroundColor = .black

        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.bouncesZoom = true
        scrollView.alwaysBounceHorizontal = false
        scrollView.alwaysBounceVertical = false
        scrollView.delegate = self
        updatePanGestureAvailability()
        contentView.addSubview(scrollView)

        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .black
        imageView.isAccessibilityElement = true
        scrollView.addSubview(imageView)

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.color = .white
        contentView.addSubview(progressView)

        errorLabel.textColor = .white
        errorLabel.font = .preferredFont(forTextStyle: .body)
        errorLabel.numberOfLines = 0
        errorLabel.textAlignment = .center

        retryButton.configuration = .bordered()
        retryButton.configuration?.title = L10n.text("重试")
        retryButton.tintColor = .white
        retryButton.addTarget(self, action: #selector(retry), for: .touchUpInside)

        errorStack.translatesAutoresizingMaskIntoConstraints = false
        errorStack.axis = .vertical
        errorStack.alignment = .center
        errorStack.spacing = 12
        errorStack.addArrangedSubview(errorLabel)
        errorStack.addArrangedSubview(retryButton)
        errorStack.isHidden = true
        contentView.addSubview(errorStack)

        NSLayoutConstraint.activate([
            progressView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            progressView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            errorStack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            errorStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            errorStack.leadingAnchor.constraint(
                greaterThanOrEqualTo: contentView.leadingAnchor,
                constant: 24
            ),
            errorStack.trailingAnchor.constraint(
                lessThanOrEqualTo: contentView.trailingAnchor,
                constant: -24
            )
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let displaySize = contentView.bounds.size
        guard displaySize.width > 0, displaySize.height > 0 else { return }
        let viewport = ReaderLayoutPolicy.pageViewport(
            in: contentView.bounds, image: imageView.image?.size, spine: spine
        )
        if scrollView.frame != viewport || imageView.bounds.size != viewport.size {
            scrollView.setZoomScale(1, animated: false)
            scrollView.frame = viewport
            imageView.frame = CGRect(origin: .zero, size: viewport.size)
            scrollView.contentSize = viewport.size
        }

        // Decode against the whole slot so fitting the loaded image won't retrigger a load.

        let scale = traitCollection.displayScale
        let pixelSize = CGSize(
            width: displaySize.width * scale,
            height: displaySize.height * scale
        )
        guard rounded(pixelSize) != rounded(lastRequestedPixelSize) else { return }
        lastRequestedPixelSize = pixelSize
        loadImage(targetPixelSize: pixelSize)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        reset()
    }

    func configure(
        rootURL: URL,
        page: PageRecord,
        loader: any ImagePageLoading
    ) {
        reset()
        self.rootURL = rootURL
        self.page = page
        self.loader = loader
        imageView.accessibilityLabel = L10n.text("第 %@ 页", String(page.pageIndex + 1))
        retryButton.accessibilityLabel = L10n.text("重试第 %@ 页", String(page.pageIndex + 1))
        setNeedsLayout()
    }

    func clear() {
        reset()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updatePanGestureAvailability()
        let horizontalInset = max((scrollView.bounds.width - imageView.frame.width) / 2, 0)
        let verticalInset = max((scrollView.bounds.height - imageView.frame.height) / 2, 0)
        scrollView.contentInset = UIEdgeInsets(
            top: verticalInset,
            left: horizontalInset,
            bottom: verticalInset,
            right: horizontalInset
        )
    }

    func toggleZoom(at point: CGPoint, animated: Bool = true) {
        guard imageView.image != nil else { return }
        if scrollView.zoomScale > scrollView.minimumZoomScale + 0.01 {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: animated)
        } else {
            let center = imageView.convert(point, from: self)
            let size = CGSize(width: scrollView.bounds.width / 2.5, height: scrollView.bounds.height / 2.5)
            scrollView.zoom(to: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                       width: size.width, height: size.height), animated: animated)
        }
    }

    @objc private func retry() {
        lastRequestedPixelSize = .zero
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func reset() {
        loadTask?.cancel()
        loadTask = nil
        loadToken = UUID()
        rootURL = nil
        page = nil
        loader = nil
        lastRequestedPixelSize = .zero
        progressView.stopAnimating()
        errorStack.isHidden = true
        errorLabel.text = nil
        imageView.image = nil
        imageView.accessibilityLabel = nil
        scrollView.setZoomScale(1, animated: false)
        updatePanGestureAvailability()
        scrollView.contentInset = .zero
    }

    private func updatePanGestureAvailability() {
        scrollView.panGestureRecognizer.isEnabled =
            scrollView.zoomScale > scrollView.minimumZoomScale
    }

    private func loadImage(targetPixelSize: CGSize) {
        guard let rootURL, let page, let loader else { return }
        loadTask?.cancel()
        let token = UUID()
        loadToken = token
        imageView.image = nil
        errorStack.isHidden = true
        progressView.startAnimating()

        loadTask = Task { [weak self] in
            do {
                let image = try await loader.loadPage(
                    rootURL: rootURL,
                    page: page,
                    targetPixelSize: targetPixelSize
                )
                try Task.checkCancellation()
                guard let self, self.loadToken == token else { return }
                self.progressView.stopAnimating()
                self.errorStack.isHidden = true
                self.imageView.image = UIImage(cgImage: image.cgImage)
                self.setNeedsLayout()
            } catch is CancellationError {
            } catch {
                guard let self, self.loadToken == token else { return }
                self.progressView.stopAnimating()
                self.imageView.image = nil
                self.errorLabel.text = error.localizedDescription
                self.errorStack.isHidden = false
            }
        }
    }

    private func rounded(_ size: CGSize) -> CGSize {
        CGSize(width: size.width.rounded(), height: size.height.rounded())
    }
}
