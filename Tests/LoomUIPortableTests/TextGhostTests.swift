import Foundation
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class TextGhostTests: XCTestCase {
    private let host = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 100, height: 100)), frame = CGRect(x: 5, y: 5, width: 10, height: 6)

    override func setUp() {
        super.setUp()
        host.wantsLayer = true
    }

    private func image() throws -> LoomPixelImage {
        try XCTUnwrap(LoomBitmap.image([UInt8](repeating: 255, count: 20 * 12 * 4), width: 20, height: 12, bytesPerRow: 80, space: LoomRasterSpace.sRGB))
    }

    func testAGhostStandsBelowTheOneItIsGivenAndLeavesWithItsOwner() throws {
        let front = LoomTextGhost(try image(), frame: frame, scale: 2)
        var back: LoomTextGhost? = LoomTextGhost(try image(), frame: frame, scale: 2, name: "word")
        front.attach(to: host)
        back?.attach(to: host, below: front)
        LoomTextGhost().attach(to: host, below: LoomTextGhost())
        XCTAssertEqual(host.layer?.sublayers?.map(\.name), ["word", nil])
        XCTAssertTrue(host.layer?.sublayers?.last === front.layer)
        back = nil
        XCTAssertEqual(host.layer?.sublayers?.count, 1)
    }

    func testATintLiesOnThePictureAndFadesAlone() throws {
        let tinted = LoomTextGhost(try image(), frame: frame, scale: 3, tint: LoomColor(red: 1, green: 0, blue: 0, alpha: 1)), plain = LoomTextGhost(try image(), frame: frame, scale: 2)
        let ink = try XCTUnwrap(tinted.layer.sublayers?.first)
        XCTAssertEqual(ink.frame, CGRect(x: 0, y: 0, width: 10, height: 6))
        XCTAssertEqual([tinted.layer.contentsScale, ink.contentsScale], [3, 3])
        tinted.opacity = 0.75
        tinted.tintOpacity = 0.5
        XCTAssertEqual([tinted.opacity, tinted.tintOpacity, Double(ink.opacity)], [0.75, 0.5, 0.5])
        plain.tintOpacity = 0.5
        XCTAssertEqual([plain.opacity, plain.tintOpacity], [1, 0])
    }

    func testAMarkIsCenteredAndAPoseMovesAndScales() throws {
        let ghost = LoomTextGhost(try image(), frame: frame, scale: 2), mark = try image()
        ghost.mark(mark)
        XCTAssertTrue(ghost.image === mark && ghost.layer.contents as AnyObject? === mark)
        XCTAssertEqual(ghost.layer.contentsGravity, .center)
        ghost.center(in: CGRect(x: 20, y: 20, width: 40, height: 40), atLeast: CGSize(width: 50, height: 10))
        XCTAssertEqual(ghost.frame, CGRect(x: 15, y: 20, width: 50, height: 40))
        ghost.center(in: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(ghost.frame, CGRect(x: -20, y: -15, width: 50, height: 40))
        ghost.pose(y: 3, scale: 0.5)
#if LOOM_PORTABLE
        XCTAssertEqual(ghost.layer.affineTransform, LoomTransform(a: 0.5, b: 0, c: 0, d: 0.5, tx: 0, ty: 3))
#else
        XCTAssertEqual(ghost.layer.affineTransform(), CGAffineTransform(a: 0.5, b: 0, c: 0, d: 0.5, tx: 0, ty: 3))
#endif
        let motion = ghost.motion("rise", in: host)
        XCTAssertTrue(motion.carrier == "rise" && motion.layer === ghost.layer && motion.flippedParent == host.isFlipped)
    }

    func testOnlyAGhostThatBlursBlurs() throws {
        let picture = try image(), sharp = LoomTextGhost(picture, frame: frame, scale: 2), soft = LoomTextGhost(picture, frame: frame, scale: 2, blurs: true)
        for radius in [0, 3, 0.0] {
            sharp.blurRadius = radius
            soft.blurRadius = radius
            XCTAssertTrue(sharp.layer.contents as AnyObject? === picture)
#if LOOM_PORTABLE
            XCTAssertEqual(soft.layer.contents as AnyObject? === picture, radius == 0)
#else
            XCTAssertNil(sharp.layer.filters)
            XCTAssertEqual(soft.layer.value(forKeyPath: "filters.gaussianBlur.inputRadius") as? Double, radius)
#endif
        }
    }
}
