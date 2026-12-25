import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class SnapshotImagesTests: XCTestCase {
    private func image(_ side: Int) throws -> LoomPixelImage {
        #if canImport(CoreGraphics)
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return try XCTUnwrap(context?.makeImage())
        #else
        return try XCTUnwrap(LoomPixelImage(width: side, height: side, bytesPerRow: side * 4, pixels: [UInt8](repeating: 0, count: side * side * 4)))
        #endif
    }

    private func width(_ images: LoomSnapshotImages, _ name: String) -> Int? {
        var width: Int?
        _ = images.loadImage(name, size: CGSize(width: 10, height: 10), scale: 2) { image, _ in width = image?.width }
        return width
    }

    func testASnapshotComesBeforeTheImageOfTheApp() throws {
        let app = LoomSnapshotImages(), images = LoomSnapshotImages(fallback: app)
        app.set(try image(1), for: "photo")
        app.set(try image(2), for: "icon")
        images.set(try image(3), for: "photo")
        XCTAssertEqual(width(images, "photo"), 3)
        XCTAssertEqual(width(images, "icon"), 2)
        XCTAssertNil(width(images, "missing"))
        XCTAssertTrue(images.handles("photo") && images.handles("icon"))
        XCTAssertFalse(images.handles("missing"))
        func isReady(_ name: String) -> Bool { images.hasReadyImage(name, size: CGSize(width: 10, height: 10), scale: 2, options: LoomImageOptions()) }
        XCTAssertTrue(isReady("photo") && isReady("icon"))
        XCTAssertFalse(isReady("missing"))
        images.set(nil, for: "photo")
        XCTAssertEqual(width(images, "photo"), 1)
        images.fallback = nil
        XCTAssertFalse(images.handles("photo"))
    }

    func testALargeViewIsCapturedSmallerButNeverLarger() {
        func scale(_ width: CGFloat, _ height: CGFloat, limit: CGFloat? = nil, requested: CGFloat? = nil, window: CGFloat? = nil) -> CGFloat? {
            LoomSnapshotImages.captureScale(of: CGSize(width: width, height: height), maximumPointSize: limit, requested: requested, window: window)
        }
        XCTAssertEqual(scale(100, 50), 2)
        XCTAssertEqual(scale(100, 50, window: 1), 1)
        XCTAssertEqual(scale(100, 50, requested: 3, window: 1), 3)
        XCTAssertEqual(scale(100, 50, requested: 0.5), 1)
        XCTAssertEqual(scale(100, 200, limit: 50, requested: 2), 0.5)
        XCTAssertEqual(scale(100, 50, limit: 400, requested: 2), 2)
        XCTAssertNil(scale(100, 0.5))
        XCTAssertNil(scale(0, 100))
    }
}
