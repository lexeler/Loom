import Foundation
@testable import LoomUI
import XCTest

final class ImageCornersTests: XCTestCase {
    private typealias Pixels = LoomImageCorners.Pixels

    private func mask(_ corner: LoomImageCorner, _ radius: Int, padding: Int = 0) -> LoomImageCornerMask {
        let disc = corner.disc(radius: radius), rowBytes = radius * 4 + padding
        var bytes = [UInt8](repeating: 0, count: rowBytes * radius)
        for y in 0 ..< radius {
            for x in 0 ..< radius {
                let dx = CGFloat(x) + 0.5 - disc.midX, dy = CGFloat(radius - y) - 0.5 - disc.midY
                bytes[y * rowBytes + x * 4 + 3] = UInt8(max(0, min(1, CGFloat(radius) + 0.5 - (dx * dx + dy * dy).squareRoot())) * 255)
            }
        }
        return LoomImageCornerMask(bytes: bytes, side: radius, rowBytes: rowBytes)
    }

    private func rounded(_ width: Int, _ height: Int, _ options: LoomImageOptions, scale: CGFloat = 1, value: UInt8 = 255, padding: Int = 0) -> (alpha: (Int, Int) -> UInt8, bytes: Pixels) {
        let rowBytes = width * 4 + padding
        var bytes = Pixels(repeating: value, count: rowBytes * height)
        LoomImageCorners.round(&bytes, width: width, height: height, rowBytes: rowBytes, options: options, scale: scale) { self.mask($0, $1, padding: 8) }
        return ({ bytes[$1 * rowBytes + $0 * 4 + 3] }, bytes)
    }

    func testRadiiFollowTheScaleAndSkipEmptyCorners() {
        let options = LoomImageOptions(topLeft: 3.7, topRight: 0, bottomLeft: -2, bottomRight: 0.4)
        XCTAssertEqual(LoomImageCorner.allCases.map { $0.pixels(in: options, scale: 2) }, [7, nil, nil, nil])
        XCTAssertEqual(LoomImageCorner.bottomRight.pixels(in: options, scale: 3), 1)
        XCTAssertNil(LoomImageCorner.topLeft.pixels(in: LoomImageOptions(radius: .infinity), scale: 1))
        XCTAssertNil(LoomImageCorner.topLeft.pixels(in: LoomImageOptions(radius: .nan), scale: 1))
    }

    func testDiscsAreCentredOnTheInnerCornerOfTheMask() {
        XCTAssertEqual(LoomImageCorner.allCases.map { $0.disc(radius: 5) }, [
            CGRect(x: 0, y: -5, width: 10, height: 10), CGRect(x: -5, y: -5, width: 10, height: 10),
            CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: -5, y: 0, width: 10, height: 10)
        ])
    }

    func testEveryCornerIsCutAndTheMiddleIsKept() {
        let output = rounded(20, 12, LoomImageOptions(radius: 5), padding: 16)
        for (x, y) in [(0, 0), (19, 0), (0, 11), (19, 11)] { XCTAssertEqual(output.alpha(x, y), 0, "\(x), \(y)") }
        for (x, y) in [(10, 0), (0, 6), (19, 6), (10, 11), (10, 6)] { XCTAssertEqual(output.alpha(x, y), 255, "\(x), \(y)") }
        for y in 0 ..< 12 {
            for x in 0 ..< 20 {
                XCTAssertEqual(output.alpha(x, y), output.alpha(19 - x, y))
                XCTAssertEqual(output.alpha(x, y), output.alpha(x, 11 - y))
            }
        }
    }

    func testRadiiLargerThanTheImageStayInside() {
        let output = rounded(4, 3, LoomImageOptions(topLeft: 9, topRight: 0, bottomLeft: 0, bottomRight: 7))
        XCTAssertEqual(output.bytes.count, 48)
        XCTAssertEqual(output.alpha(0, 0), 0)
        XCTAssertEqual(output.alpha(3, 2), 0)
        XCTAssertEqual(LoomImageCorner.bottomRight.placement(side: 7, width: 4, height: 3)?.columns, 3 ..< 7)
        XCTAssertEqual(LoomImageCorner.bottomRight.placement(side: 7, width: 4, height: 3)?.rows, 4 ..< 7)
        XCTAssertNil(LoomImageCorner.topLeft.placement(side: 0, width: 4, height: 3))
    }

    func testPremultipliedPixelsAreScaledByTheMask() {
        var pixels = Pixels([200, 100, 50, 128, 255, 255, 255, 255])
        let mask = LoomImageCornerMask(bytes: [0, 0, 0, 128], side: 1, rowBytes: 4)
        LoomImageCorners.round(&pixels, width: 2, height: 1, rowBytes: 8, options: LoomImageOptions(topLeft: 1), scale: 1) { _, _ in mask }
        XCTAssertEqual(Array(pixels), [100, 50, 25, 64, 255, 255, 255, 255])
    }

    func testBuffersAndMasksThatAreTooShortAreLeftAlone() {
        var pixels = Pixels(repeating: 255, count: 12)
        LoomImageCorners.round(&pixels, width: 2, height: 2, rowBytes: 8, options: LoomImageOptions(radius: 1), scale: 1) { self.mask($0, $1) }
        XCTAssertEqual(pixels, Pixels(repeating: 255, count: 12))
        var whole = Pixels(repeating: 255, count: 16)
        LoomImageCorners.round(&whole, width: 2, height: 2, rowBytes: 8, options: LoomImageOptions(radius: 1), scale: 1) { _, _ in
            LoomImageCornerMask(bytes: [0, 0, 0], side: 1, rowBytes: 4)
        }
        XCTAssertEqual(whole, Pixels(repeating: 255, count: 16))
    }

    func testMasksAreMadeOnceAndTheStoreStaysSmall() {
        let masks = LoomImageCornerMasks(limit: 3)
        var made: [CGRect] = []
        func use(_ corner: LoomImageCorner, _ radius: Int) {
            _ = masks.mask(corner, radius: radius) { made.append($0); return self.mask(corner, radius) }
        }
        use(.topLeft, 2)
        use(.topLeft, 2)
        use(.topRight, 2)
        XCTAssertEqual(made.count, 2)
        use(.topLeft, 3)
        use(.topLeft, 4)
        XCTAssertEqual(masks.count, 1)
        XCTAssertNil(masks.mask(.topLeft, radius: 9) { _ in nil })
        XCTAssertEqual(masks.count, 1)
    }
}
