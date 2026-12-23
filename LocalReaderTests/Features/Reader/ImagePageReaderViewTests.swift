import UIKit
import XCTest
@testable import LocalReader

@MainActor
final class ImagePageReaderViewTests: XCTestCase {
    func testFullScreenReturnButtonStaysReachableBelowMacWindowControls() {
        let bottom = ReaderTopBar.topInset + ReaderTopBar.height
        XCTAssertTrue(ReaderTopBar.isVisible(at: 0, alreadyVisible: false))
        XCTAssertTrue(ReaderTopBar.isVisible(at: bottom, alreadyVisible: false))
        XCTAssertTrue(ReaderTopBar.isVisible(at: bottom + 8, alreadyVisible: true))
        XCTAssertFalse(ReaderTopBar.isVisible(at: bottom + 8, alreadyVisible: false))
        XCTAssertFalse(ReaderTopBar.isVisible(at: 220, alreadyVisible: true))
    }

    func testPortraitImagesMeetAtSpineOnWideScreensWithoutCropping() {
        let half = CGRect(x: 0, y: 0, width: 1280, height: 1606)
        let image = CGSize(width: 1024, height: 1536)
        let left = ReaderLayoutPolicy.pageViewport(in: half, image: image, spine: .right)
        let right = ReaderLayoutPolicy.pageViewport(in: half, image: image, spine: .left)
        XCTAssertEqual(left.maxX, half.width, accuracy: 0.001)
        XCTAssertEqual(right.minX, 0)
        XCTAssertEqual(left.width, right.width)
        XCTAssertEqual(left.width / left.height, image.width / image.height, accuracy: 0.001)
        XCTAssertGreaterThan(left.minX, 0)
    }

    func testSinglePageAndWidthLimitedImagesKeepOriginalViewport() {
        let slot = CGRect(x: 0, y: 0, width: 800, height: 1000)
        XCTAssertEqual(ReaderLayoutPolicy.pageViewport(in: slot, image: CGSize(width: 2, height: 3), spine: nil), slot)
        XCTAssertEqual(ReaderLayoutPolicy.pageViewport(in: slot, image: CGSize(width: 3, height: 2), spine: .left), slot)
        XCTAssertEqual(ReaderLayoutPolicy.pageViewport(in: slot, image: nil, spine: .right), slot)
    }

    func testReaderInstallsUnmodifiedArrowCommands() {
        let reader = ReaderDocumentController()
        let commands = reader.keyCommands ?? []
        XCTAssertEqual(commands.compactMap(\.input), [UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow])
        XCTAssertTrue(commands.allSatisfy { $0.modifierFlags.isEmpty && $0.wantsPriorityOverSystemBehavior })
    }

    func testLayoutPolicyUsesTwoPagesForLandscapeIPadAndMac() {
        XCTAssertEqual(
            ReaderLayoutPolicy.pagesPerSpread(containerSize: CGSize(width: 1280, height: 803), idiom: .mac),
            2
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.pagesPerSpread(
                containerSize: CGSize(width: 1_024, height: 768),
                idiom: .pad
            ),
            2
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.pagesPerSpread(
                containerSize: CGSize(width: 768, height: 1_024),
                idiom: .pad
            ),
            1
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.pagesPerSpread(
                containerSize: CGSize(width: 844, height: 390),
                idiom: .phone
            ),
            1
        )
    }

    func testLayoutPolicyHonorsExplicitPageModes() {
        let portraitPhone = CGSize(width: 390, height: 844)

        XCTAssertEqual(
            ReaderLayoutPolicy.pagesPerSpread(
                containerSize: portraitPhone,
                idiom: .phone,
                mode: .single
            ),
            1
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.pagesPerSpread(
                containerSize: portraitPhone,
                idiom: .phone,
                mode: .double
            ),
            2
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.pagesPerSpread(
                containerSize: CGSize(width: 1_024, height: 768),
                idiom: .pad,
                mode: .automatic
            ),
            2
        )
    }

    func testScrollDirectionAutomaticallyUsesVerticalForPortraitAndHorizontalForLandscape() {
        XCTAssertEqual(
            ReaderLayoutPolicy.scrollDirection(
                containerSize: CGSize(width: 390, height: 844),
                idiom: .phone
            ),
            .vertical
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.scrollDirection(
                containerSize: CGSize(width: 1_024, height: 768),
                idiom: .pad
            ),
            .horizontal
        )
    }

    func testScrollDirectionHonorsExplicitReaderSetting() {
        let portrait = CGSize(width: 390, height: 844)

        XCTAssertEqual(
            ReaderLayoutPolicy.scrollDirection(
                containerSize: portrait,
                idiom: .phone,
                mode: .horizontal
            ),
            .horizontal
        )
        XCTAssertEqual(
            ReaderLayoutPolicy.scrollDirection(
                containerSize: CGSize(width: 1_024, height: 768),
                idiom: .pad,
                mode: .vertical
            ),
            .vertical
        )
    }

    func testPaginationMapsPagesToDualPageSpreadsAndKeepsOddFinalPage() {
        let pagination = ReaderPagination(pageCount: 5, pagesPerSpread: 2)

        XCTAssertEqual(pagination.spreadCount, 3)
        XCTAssertEqual(pagination.pageIndices(forSpread: 0), [0, 1])
        XCTAssertEqual(pagination.pageIndices(forSpread: 1), [2, 3])
        XCTAssertEqual(pagination.pageIndices(forSpread: 2), [4])
        XCTAssertEqual(pagination.spreadIndex(containingPage: 3), 1)
        XCTAssertEqual(pagination.leadingPageIndex(forSpread: 2), 4)
    }

    func testPaginationClampsSliderAndSpreadIndices() {
        let pagination = ReaderPagination(pageCount: 5, pagesPerSpread: 2)

        XCTAssertEqual(pagination.clampedPageIndex(-3), 0)
        XCTAssertEqual(pagination.clampedPageIndex(99), 4)
        XCTAssertEqual(pagination.spreadIndex(containingPage: 99), 2)
        XCTAssertEqual(pagination.leadingPageIndex(forSpread: 99), 4)
    }

    func testPaginationNavigatesBySpreadAndClampsAtBoundaries() {
        let pagination = ReaderPagination(pageCount: 5, pagesPerSpread: 2)

        XCTAssertEqual(pagination.nextSpreadIndex(from: 0), 1)
        XCTAssertEqual(pagination.nextSpreadIndex(from: 1), 2)
        XCTAssertNil(pagination.nextSpreadIndex(from: 2))
        XCTAssertEqual(pagination.previousSpreadIndex(from: 2), 1)
        XCTAssertEqual(pagination.previousSpreadIndex(from: 0), 0)
        XCTAssertNil(pagination.previousSpreadIndex(from: -1))
        XCTAssertNil(pagination.previousSpreadIndex(from: 99))
    }

    func testPageDescriptionUsesStableAccessibilityText() {
        XCTAssertEqual(
            ReadingProgress(pageIndex: 0, pageCount: 2)?.pageLabel,
            L10n.text("第 %@ 页，共 %@ 页", "1", "2")
        )
        XCTAssertEqual(ReadingProgress(pageIndex: 99, pageCount: 2)?.pageIndex, 1)
        XCTAssertNil(ReadingProgress(pageIndex: 0, pageCount: 0))
    }

    func testCenterTapUsesVisibleBoundsAfterPaging() {
        let visibleBounds = CGRect(x: 1_024, y: 0, width: 1_024, height: 768)

        XCTAssertTrue(
            ReaderChromeTapPolicy.shouldToggle(
                at: CGPoint(x: 1_536, y: 384),
                in: visibleBounds
            )
        )
        XCTAssertFalse(
            ReaderChromeTapPolicy.shouldToggle(
                at: CGPoint(x: 1_126, y: 384),
                in: visibleBounds
            )
        )
    }

    func testCenterTapDoesNotCaptureControlsInsideReader() {
        let container = UIView()
        let retryButton = UIButton(type: .system)
        container.addSubview(retryButton)

        XCTAssertFalse(
            ReaderChromeTapPolicy.shouldReceive(touchView: retryButton)
        )
        XCTAssertTrue(
            ReaderChromeTapPolicy.shouldReceive(touchView: container)
        )
    }

    func testReusableCellResetsZoomAndImage() throws {
        let cell = ZoomableImagePageCell(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let scrollView = try XCTUnwrap(
            cell.contentView.subviews.compactMap { $0 as? UIScrollView }.first
        )
        let imageView = try XCTUnwrap(
            scrollView.subviews.compactMap { $0 as? UIImageView }.first
        )
        imageView.image = UIImage(systemName: "doc")
        scrollView.setZoomScale(3, animated: false)

        cell.prepareForReuse()

        XCTAssertEqual(scrollView.zoomScale, 1)
        XCTAssertNil(imageView.image)
    }

    func testPageCellCapturesPanOnlyWhileImageIsZoomed() throws {
        let cell = ZoomableImagePageCell(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let scrollView = try XCTUnwrap(
            cell.contentView.subviews.compactMap { $0 as? UIScrollView }.first
        )

        XCTAssertFalse(scrollView.panGestureRecognizer.isEnabled)

        scrollView.setZoomScale(2, animated: false)
        cell.scrollViewDidZoom(scrollView)
        XCTAssertTrue(scrollView.panGestureRecognizer.isEnabled)

        scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
        cell.scrollViewDidZoom(scrollView)
        XCTAssertFalse(scrollView.panGestureRecognizer.isEnabled)
    }
}

extension ImagePageReaderViewTests {
    func testMangaReverseSpreadsAreSymmetricAndKeepOddLastPage() {
        let p = ReaderPagination(pageCount: 5, pagesPerSpread: 2)
        XCTAssertEqual(p.mappedSpread(0, reversed: true), 2)
        XCTAssertEqual(p.pageIndices(forSpread: p.mappedSpread(0, reversed: true)), [4])
        for index in 0..<p.spreadCount {
            let offset = p.mappedSpread(index, reversed: true)
            XCTAssertEqual(index, p.mappedSpread(offset, reversed: true))
        }
        XCTAssertEqual(ReaderLayoutPolicy.scrollDirection(containerSize: .zero, idiom: .phone,
                                                         mode: .rightToLeft), .horizontal)
    }

    func testDoubleTapZoomAndRestore() throws {
        let cell = ZoomableImagePageCell(frame: CGRect(x: 0, y: 0, width: 360, height: 500))
        let scroll = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UIScrollView }.first)
        let image = try XCTUnwrap(scroll.subviews.compactMap { $0 as? UIImageView }.first)
        cell.layoutIfNeeded()
        image.image = UIImage(systemName: "book")
        cell.toggleZoom(at: CGPoint(x: 100, y: 200), animated: false)
        XCTAssertEqual(scroll.zoomScale, 2.5, accuracy: 0.01)
        cell.toggleZoom(at: CGPoint(x: 200, y: 100), animated: false)
        XCTAssertEqual(scroll.zoomScale, 1)
    }
}
