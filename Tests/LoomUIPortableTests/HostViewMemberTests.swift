import Foundation
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest
#if !LOOM_PORTABLE
import AppKit
#endif

final class HostViewMemberTests: XCTestCase {
    private final class Video: LoomHostView {
        override var mouseDownCanMoveWindow: Bool { true }
    }

    private let page = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
    private let video = LoomHostView(frame: CGRect(x: 10, y: 20, width: 40, height: 20))
    private let corner = LoomHostView(frame: CGRect(x: 0, y: 0, width: 5, height: 5))

    #if LOOM_PORTABLE
    private lazy var window = LoomViewWindow(size: CGSize(width: 200, height: 200))
    private func showPage() { window.root.addSubview(page) }
    #else
    private lazy var window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
    private func showPage() { window.contentView = page }
    #endif

    override func setUp() {
        video.addSubview(corner)
        page.addSubview(video)
    }

    private func image(_ width: Int, _ height: Int, _ red: (Int) -> UInt8) -> LoomPixelImage? {
        LoomBitmap.image((0 ..< width * height).flatMap { [0, 0, red($0), 255] }, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB)
    }

    private func reds(_ image: LoomPixelImage) throws -> [UInt8] {
        let grid = try XCTUnwrap(image.bgraPixels(space: LoomRasterSpace.sRGB))
        return (0 ..< image.height).flatMap { y in (0 ..< image.width).map { grid.pixels[y * grid.bytesPerRow + $0 * 4 + 2] } }
    }

    private func rounded(_ point: CGPoint) -> [Int] { [Int((point.x * 100).rounded()), Int((point.y * 100).rounded())] }
    private func rounded(_ rect: CGRect) -> [Int] { rounded(rect.origin) + rounded(CGPoint(x: rect.width, y: rect.height)) }

    private func place(_ frame: CGRect, turned degrees: CGFloat) {
        video.frameCenterRotation = 0
        video.frame = frame
        video.frameCenterRotation = degrees
    }

    func testAPictureIsTurnedBackFromEveryOrientation() throws {
        let stored = try XCTUnwrap(image(3, 2) { UInt8($0 * 50) })
        let expected: [(UInt32, Int, [UInt8])] = [(1, 3, [0, 50, 100, 150, 200, 250]), (2, 3, [100, 50, 0, 250, 200, 150]), (3, 3, [250, 200, 150, 100, 50, 0]), (4, 3, [150, 200, 250, 0, 50, 100]),
                                                  (5, 2, [0, 150, 50, 200, 100, 250]), (6, 2, [100, 250, 50, 200, 0, 150]), (7, 2, [250, 100, 200, 50, 150, 0]), (8, 2, [150, 0, 200, 50, 250, 100])]
        for (orientation, width, order) in expected {
            let turned = try XCTUnwrap(LoomImageTransform.undoOrientation(rawValue: orientation, of: stored))
            XCTAssertEqual([turned.width, turned.height], [width, 6 / width], "\(orientation)")
            XCTAssertEqual(try reds(turned), order, "\(orientation)")
        }
    }

    func testAViewTurnsAroundItsCenterWithEverythingInIt() {
        let expected: [(CGFloat, corner: [Int], side: [Int], box: [Int])] = [
            (0, [1000, 2000], [5000, 3000], [1000, 2000, 4000, 2000]), (90, [4000, 1000], [3000, 5000], [2000, 1000, 2000, 4000]),
            (180, [5000, 4000], [1000, 3000], [1000, 2000, 4000, 2000]), (-90, [2000, 5000], [3000, 1000], [2000, 1000, 2000, 4000]),
            (30, [1768, 1134], [4732, 4000], [768, 1134, 4464, 3732]),
        ]
        for (degrees, corner, side, box) in expected {
            place(CGRect(x: 10, y: 20, width: 40, height: 20), turned: degrees)
            XCTAssertEqual(video.frameCenterRotation, degrees, accuracy: 0.001)
            XCTAssertEqual(rounded(video.convert(CGPoint.zero, to: page)), corner, "\(degrees)")
            XCTAssertEqual(rounded(page.convert(CGPoint(x: 40, y: 10), from: video)), side, "\(degrees)")
            XCTAssertEqual(rounded(page.convert(video.bounds, from: video)), box, "\(degrees)")
            XCTAssertEqual(rounded(video.convert(video.convert(CGPoint(x: 7, y: 3), to: page), from: page)), [700, 300], "\(degrees)")
        }
    }

    func testATurnedViewIsHitWhereItIsShown() {
        func hit(_ x: CGFloat, _ y: CGFloat) -> String {
            let found = video.hitTest(CGPoint(x: x, y: y))
            return found === corner ? "corner" : found === video ? "video" : "nothing"
        }
        XCTAssertEqual([hit(12, 22), hit(45, 30), hit(38, 12)], ["corner", "video", "nothing"])
        place(video.frame, turned: 90)
        XCTAssertEqual([hit(38, 12), hit(30, 45), hit(12, 30)], ["corner", "video", "nothing"])
        place(CGRect(x: 10, y: 20, width: 40, height: 20), turned: -90)
        XCTAssertEqual([hit(22, 48), hit(30, 12), hit(12, 22)], ["corner", "video", "nothing"])
        video.isHidden = true
        XCTAssertEqual(hit(30, 12), "nothing")
    }

    func testATurnedViewThatIsResizedTurnsAroundItsNewCenter() {
        for size in [CGSize(width: 40, height: 20), CGSize(width: 80, height: 50), CGSize(width: 0, height: 0), CGSize(width: 30, height: 60)] {
            place(CGRect(x: 100 - size.width / 2, y: 100 - size.height / 2, width: size.width, height: size.height), turned: 90)
            XCTAssertEqual(video.bounds.size, size)
            XCTAssertEqual(rounded(page.convert(video.bounds, from: video)), rounded(CGRect(x: 100 - size.height / 2, y: 100 - size.width / 2, width: size.height, height: size.width)))
        }
    }

    func testTurnsOfNestedViewsAddUp() {
        place(CGRect(x: 10, y: 20, width: 40, height: 20), turned: 90)
        corner.frameCenterRotation = 90
        XCTAssertEqual(rounded(corner.convert(CGPoint.zero, to: page)), [4000, 1500])
        XCTAssertEqual(rounded(corner.convert(CGPoint(x: 40, y: 15), from: page)), [0, 0])
        corner.frameCenterRotation = -90
        XCTAssertEqual(rounded(corner.convert(CGPoint.zero, to: page)), [3500, 1000])
    }

    func testTheSnapshotOfAViewHasItsSizeAndPicture() throws {
        let picture = try XCTUnwrap(image(1, 1) { _ in 200 })
        video.layer?.contents = picture
        XCTAssertNil(InteractionContentAnchor(view: video).resolve())
        showPage()
        let source = try XCTUnwrap(InteractionContentAnchor(view: video).resolve())
        let snapshot = try XCTUnwrap(source.snapshotView())
        XCTAssertFalse(snapshot === video)
        XCTAssertNil(snapshot.superview)
        XCTAssertEqual(snapshot.frame, CGRect(x: 0, y: 0, width: 40, height: 20))
        XCTAssertNotNil(snapshot.layer?.contents)
        let image = try XCTUnwrap(source.transitionImage())
        XCTAssertEqual(image.size, CGSize(width: 40, height: 20))
    }

    func testAHostSaysWhatItsWindowAndItsLayerDo() {
        XCTAssertTrue(Video(frame: .zero).mouseDownCanMoveWindow)
        video.layerContentsRedrawPolicy = .duringViewResize
        XCTAssertEqual(video.layerContentsRedrawPolicy, .duringViewResize)
    }
}
