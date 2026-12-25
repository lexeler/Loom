import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

#if !canImport(CoreGraphics)
final class IconBitmapTests: XCTestCase {
    private final class Target: LoomIconPaintTarget {
        var calls: [String] = []
        var pixels: LoomPixelImage?
        var ink: LoomColor?
        var bounds: [CGRect] = []

        func save() { calls.append("save") }
        func restore() { calls.append("restore") }
        func draw(_ image: LoomPixelImage, in rect: CGRect) {
            pixels = image
            bounds.append(rect)
            calls.append("draw")
        }
        func clip(_ rect: CGRect, mask: LoomPixelImage) {
            pixels = mask
            bounds.append(rect)
            calls.append("clip")
        }
        func beginLayer() { calls.append("begin") }
        func sourceIn() { calls.append("sourceIn") }
        func fill(_ rect: CGRect, color: LoomColor) {
            ink = color
            bounds.append(rect)
            calls.append("fill")
        }
        func endLayer() { calls.append("end") }
    }

    func testPaddedBitmapPaintsDirectlyOrAsAnIsolatedTintedLayer() throws {
        let image = try XCTUnwrap(LoomPixelImage(width: 3, height: 2, bytesPerRow: 16, pixels: Array(repeating: 0, count: 32)))
        let bitmap = LoomIconBitmap(image: image, color: nil)
        let rect = CGRect(x: -1, y: 2, width: 7, height: 5)
        XCTAssertEqual(bitmap.bytes, 32)
        let direct = Target()
        bitmap.paint(on: direct, rect: rect, tint: nil)
        XCTAssertEqual(direct.calls, ["draw"])
        XCTAssertTrue(direct.pixels === image)
        XCTAssertEqual(direct.bounds, [rect])
        let target = Target()
        bitmap.paint(on: target, rect: rect, tint: .white)
        XCTAssertEqual(target.calls, ["save", "begin", "draw", "sourceIn", "fill", "end", "restore"])
        XCTAssertEqual(target.bounds, [rect, rect])
        XCTAssertEqual(target.ink, .white)
    }

    func testMaskPrefersExplicitTintAndSkipsEmptyDestinations() throws {
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        let bitmap = LoomIconBitmap(image: image, color: .black)
        let rect = CGRect(x: 1, y: 1, width: 1, height: 1)
        for tint in [nil, LoomColor.white] {
            let target = Target()
            for empty in [CGRect.zero, CGRect(x: 1, y: 1, width: 0, height: 1), CGRect(x: 1, y: 1, width: 1, height: 0)] { bitmap.paint(on: target, rect: empty, tint: tint) }
            XCTAssertTrue(target.calls.isEmpty)
            bitmap.paint(on: target, rect: rect, tint: tint)
            XCTAssertTrue(target.pixels === image)
            XCTAssertEqual(target.calls, ["save", "clip", "fill", "restore"])
            XCTAssertEqual(target.bounds, [rect, rect])
            XCTAssertEqual(target.ink, tint ?? .black)
        }
    }
}
#endif
