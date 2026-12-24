#if LOOM_PORTABLE && !canImport(CoreGraphics)
import Foundation
import LoomCore
@testable import LoomUI
import XCTest

private extension LoomColorSpace {
    static let sRGBSpace = LoomColorSpace(name: "sRGB")!
}

final class PortableSelectionShapeTests: XCTestCase {
    private func alpha(_ image: LoomPixelImage, _ x: Int, _ y: Int) -> UInt8 { image.pixels[y * image.bytesPerRow + x * 4 + 3] }

    func testAPathRoundsEveryCornerOfItsLines() {
        let path = LoomSelectionShape.path([CGRect(x: 0, y: 0, width: 60, height: 16), CGRect(x: 0, y: 16, width: 200, height: 16)], radius: 4)
        XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 200, height: 32))
        XCTAssertEqual(path.elements.filter { if case .curve = $0 { return true } else { return false } }.count, 6)
        let data = LoomSelectionShape.svg(path, offset: CGPoint(x: 10, y: 5))
        XCTAssertTrue(data.hasPrefix("M"))
        XCTAssertTrue(data.hasSuffix("Z"))
        XCTAssertFalse(data.contains("nan"))
        XCTAssertTrue(LoomSelectionShape.path([], radius: 4).isEmpty)
        XCTAssertEqual(LoomSelectionShape.svg(LoomSelectionShape.path([], radius: 4)), "")
    }

    func testABlockIsFilledUpToItsRoundCorners() throws {
        let rects = [CGRect(x: 10, y: 20, width: 40, height: 20)]
        let block = try XCTUnwrap(LoomSelectionShape.blockImage(rects, color: LoomColor(red: 1, green: 0, blue: 0, alpha: 1), scale: 2, space: .sRGBSpace, outerRadius: 8, innerRadius: 4, flipped: true))
        XCTAssertEqual(block.origin, CGPoint(x: 10, y: 20))
        XCTAssertEqual([block.image.width, block.image.height], [80, 40])
        XCTAssertEqual(alpha(block.image, 40, 20), 255)
        XCTAssertEqual(alpha(block.image, 0, 0), 0)
        XCTAssertEqual(alpha(block.image, 79, 39), 0)
        XCTAssertEqual(alpha(block.image, 0, 20), 255)
        XCTAssertEqual(Array(block.image.pixels[(20 * block.image.bytesPerRow + 160)..<(20 * block.image.bytesPerRow + 164)]), [0, 0, 255, 255])
        let rounded = (0..<16).flatMap { y in (0..<16).map { x in alpha(block.image, x, y) } }.reduce(0.0) { $0 + Double($1) / 255 }
        XCTAssertEqual(rounded, 64 * .pi, accuracy: 2)
    }

    func testAShorterLineLeavesARoundInnerCorner() throws {
        let rects = [CGRect(x: 0, y: 0, width: 20, height: 20), CGRect(x: 0, y: 20, width: 40, height: 20)]
        let block = try XCTUnwrap(LoomSelectionShape.blockImage(rects, color: LoomColor(red: 0, green: 0, blue: 0, alpha: 0.5), scale: 1, space: .sRGBSpace, outerRadius: 6, innerRadius: 4, flipped: true))
        XCTAssertEqual(alpha(block.image, 10, 20), 128)
        XCTAssertGreaterThan(alpha(block.image, 20, 19), 60)
        XCTAssertEqual(alpha(block.image, 30, 10), 0)
        XCTAssertNil(LoomSelectionShape.blockImage([], color: .black, scale: 1, space: .sRGBSpace, outerRadius: 1, innerRadius: 1, flipped: true))
    }
}
#endif
