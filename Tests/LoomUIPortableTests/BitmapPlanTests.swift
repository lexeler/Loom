import Foundation
import XCTest
@testable import LoomUI

final class BitmapPlanTests: XCTestCase {
    private final class Surface {
        var users = 0
    }

    func testRowsAreAlignedAndNeverShorterThanTheirPixels() {
        for bytesPerPixel in [4, 8] {
            for width in 1...600 {
                let row = LoomBitmapPlan.rowBytes(width, bytesPerPixel: bytesPerPixel)
                XCTAssertEqual(row % 64, 0)
                XCTAssertGreaterThanOrEqual(row, width * bytesPerPixel)
                XCTAssertLessThan(row - width * bytesPerPixel, 64)
            }
        }
        XCTAssertEqual(LoomBitmapPlan.rowBytes(16), 64)
        XCTAssertEqual(LoomBitmapPlan.rowBytes(17), 128)
        XCTAssertEqual(LoomBitmapPlan.rowBytes(9, bytesPerPixel: 8), 128)
    }

    func testEmptyOverflowingAndUnknownFormatsAreRefused() {
        XCTAssertNil(LoomBitmapPlan(width: 0, height: 10))
        XCTAssertNil(LoomBitmapPlan(width: 10, height: 0))
        XCTAssertNil(LoomBitmapPlan(width: -4, height: 10))
        XCTAssertNil(LoomBitmapPlan(width: 10, height: -4))
        XCTAssertNil(LoomBitmapPlan(width: Int.max / 2, height: Int.max / 2))
        XCTAssertNil(LoomBitmapPlan(width: 1 << 20, height: Int.max / 4))
        XCTAssertNil(LoomBitmapPlan(width: 10, height: 10, bitsPerComponent: 5))
        let widest = Int(Int32.max)
        XCTAssertNotNil(LoomBitmapPlan(width: widest / 4, height: 1))
        XCTAssertNil(LoomBitmapPlan(width: widest / 4 + 1, height: 1))
        XCTAssertNotNil(LoomBitmapPlan(width: widest / 8, height: 1, bitsPerComponent: 16))
        XCTAssertNil(LoomBitmapPlan(width: widest / 8 + 1, height: 1, bitsPerComponent: 16))
    }

    func testALineOfTextFillsWholePixelsAndIsNeverEmpty() {
        let line = LoomLineExtent(width: 20.2, ascent: 9.5, descent: 2.6)
        let sharp = LoomLineBitmapPlan(line, scale: 2)
        XCTAssertEqual([sharp.width, sharp.height], [41, 25])
        XCTAssertEqual(sharp.size, CGSize(width: 20.5, height: 12.5))
        let plain = LoomLineBitmapPlan(line, scale: 0.5)
        XCTAssertEqual(plain.scale, 1)
        XCTAssertEqual(plain.size, CGSize(width: 21, height: 13))
        let empty = LoomLineBitmapPlan(LoomLineExtent(width: 0, ascent: 0, descent: 0), scale: 2)
        XCTAssertEqual(empty.size, CGSize(width: 0.5, height: 0.5))
    }

    func testOnlySmallSurfacesAreReused() throws {
        let small = try XCTUnwrap(LoomBitmapPlan(width: 64, height: 127))
        XCTAssertEqual(small.bytesPerRow, 256)
        XCTAssertTrue(small.reusesSurface)
        XCTAssertFalse(try XCTUnwrap(LoomBitmapPlan(width: 64, height: 128)).reusesSurface)
        let deep = try XCTUnwrap(LoomBitmapPlan(width: 64, height: 63, bitsPerComponent: 16))
        XCTAssertEqual(deep.bytesPerRow, 512)
        XCTAssertTrue(deep.reusesSurface)
        XCTAssertFalse(try XCTUnwrap(LoomBitmapPlan(width: 64, height: 64, bitsPerComponent: 16)).reusesSurface)
    }

    func testPicturesOfNearlyTheSameWidthShareOneCanvas() throws {
        for width in 193...208 {
            XCTAssertEqual(LoomBitmapPlan.canvasWidth(width, height: 22, sharingStride: true), 208)
            XCTAssertEqual(LoomBitmapPlan.canvasWidth(width, height: 22, sharingStride: false), width)
        }
        XCTAssertEqual(LoomBitmapPlan.canvasWidth(401, height: 50, sharingStride: true), 401)
        XCTAssertEqual(LoomBitmapPlan.canvasWidth(401, height: 19, sharingStride: true), 416)
        XCTAssertEqual(LoomBitmapPlan.canvasWidth(8192, height: 1, sharingStride: true), 8192)
        XCTAssertEqual(LoomBitmapPlan.canvasWidth(0, height: 22, sharingStride: true), 0)
        XCTAssertEqual(LoomBitmapPlan.canvasWidth(20, height: 0, sharingStride: true), 20)
        for width in stride(from: 1, to: 9000, by: 37) {
            for height in [1, 3, 22, 64, 200, 511, 600] {
                let canvas = LoomBitmapPlan.canvasWidth(width, height: height, sharingStride: true)
                XCTAssertGreaterThanOrEqual(canvas, width)
                XCTAssertEqual(LoomBitmapPlan.rowBytes(canvas), LoomBitmapPlan.rowBytes(width))
                if canvas != width { XCTAssertTrue(try XCTUnwrap(LoomBitmapPlan(width: canvas, height: height)).reusesSurface) }
            }
        }
    }

    func testSidesCoverAtLeastOnePointAndOnePixel() {
        XCTAssertEqual(LoomBitmapPlan.side(10, scale: 2), 20)
        XCTAssertEqual(LoomBitmapPlan.side(10.4, scale: 2), 20)
        XCTAssertEqual(LoomBitmapPlan.side(0, scale: 2), 2)
        XCTAssertEqual(LoomBitmapPlan.side(-3, scale: 1.5), 1)
        XCTAssertEqual(LoomBitmapPlan.side(1, scale: 0.25), 1)
    }

    func testBytesHoldAPictureOnlyWithEveryRowInFull() {
        XCTAssertTrue(LoomBitmapPlan.holds(64 * 3, width: 16, height: 3, bytesPerRow: 64))
        XCTAssertTrue(LoomBitmapPlan.holds(64 * 3 + 5, width: 9, height: 3, bytesPerRow: 64))
        XCTAssertFalse(LoomBitmapPlan.holds(64 * 3 - 1, width: 16, height: 3, bytesPerRow: 64))
        XCTAssertFalse(LoomBitmapPlan.holds(64 * 3, width: 17, height: 3, bytesPerRow: 64))
        XCTAssertFalse(LoomBitmapPlan.holds(64, width: 0, height: 1, bytesPerRow: 64))
        XCTAssertFalse(LoomBitmapPlan.holds(64, width: 1, height: 0, bytesPerRow: 64))
        XCTAssertFalse(LoomBitmapPlan.holds(64, width: 1, height: 1, bytesPerRow: 0))
    }

    func testAPointFindsItsPixelInPaddedRows() {
        func offset(_ x: CGFloat, _ y: CGFloat) -> Int? {
            LoomBitmapPlan.offset(of: CGPoint(x: x, y: y), scale: 2, width: 20, height: 10, bytesPerRow: 128)
        }
        XCTAssertEqual(offset(0, 0), 0)
        XCTAssertEqual(offset(0.5, 0), 4)
        XCTAssertEqual(offset(3.9, 2.2), 4 * 128 + 7 * 4)
        XCTAssertEqual(offset(9.9, 4.9), 9 * 128 + 19 * 4)
        XCTAssertNil(offset(10, 0))
        XCTAssertNil(offset(0, 5))
        XCTAssertNil(offset(-1, 0))
        XCTAssertNil(offset(0, -1))
        XCTAssertNil(offset(-0.25, 0))
        XCTAssertNil(offset(0, -0.25))
        XCTAssertNil(offset(.nan, 0))
        XCTAssertNil(offset(0, .infinity))
        XCTAssertNil(offset(.greatestFiniteMagnitude, 0))
    }

    func testASurfaceComesBackOnlyAfterItWasReturned() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 4)
        let first = pool.take(1)
        XCTAssertNil(first.surface)
        let surface = Surface()
        pool.put(surface, in: first.slot)
        let second = pool.take(1)
        XCTAssertTrue(second.surface === surface)
        XCTAssertTrue(second.slot === first.slot)
        XCTAssertNil(pool.take(1).surface)
        XCTAssertNil(pool.take(2).surface)
        pool.put(surface, in: second.slot)
        XCTAssertNil(pool.take(3).surface)
        XCTAssertTrue(pool.take(1).surface === surface)
    }

    func testAFullPoolStartsOverAndForgetsReturnedSurfaces() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 3)
        for key in 1...3 { pool.put(Surface(), in: pool.take(key).slot) }
        let held = pool.take(3)
        XCTAssertNotNil(held.surface)
        XCTAssertNil(pool.take(4).surface)
        pool.put(Surface(), in: held.slot)
        for key in 1...3 { XCTAssertNil(pool.take(key).surface) }
    }

    func testNoSurfaceIsUsedTwiceAtTheSameTime() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 4)
        let lock = NSLock()
        var made = 0
        var shared = 0
        DispatchQueue.concurrentPerform(iterations: 4000) { index in
            let taken = pool.take(index % 6)
            let surface = taken.surface ?? Surface()
            lock.lock()
            if taken.surface == nil { made += 1 }
            surface.users += 1
            if surface.users > 1 { shared += 1 }
            lock.unlock()
            lock.lock()
            surface.users -= 1
            lock.unlock()
            pool.put(surface, in: taken.slot)
        }
        XCTAssertEqual(shared, 0)
        XCTAssertGreaterThan(made, 0)
    }

    func testPoolReusesMultipleSurfacesPerSlotUpToCapAndClearsOnRemoveAll() {
        let pool = LoomBitmapPool<Int, Surface>(limit: 4, perSlot: 3)
        let t1 = pool.take(7)
        let t2 = pool.take(7)
        let t3 = pool.take(7)
        let t4 = pool.take(7)
        XCTAssertNil(t1.surface)
        XCTAssertNil(t2.surface)
        XCTAssertNil(t3.surface)
        XCTAssertTrue(t1.slot === t2.slot && t2.slot === t3.slot)

        let s1 = Surface(), s2 = Surface(), s3 = Surface(), s4 = Surface()
        pool.put(s1, in: t1.slot)
        pool.put(s2, in: t2.slot)
        pool.put(s3, in: t3.slot)
        pool.put(s4, in: t4.slot)

        let r1 = pool.take(7).surface
        let r2 = pool.take(7).surface
        let r3 = pool.take(7).surface
        let r4 = pool.take(7).surface
        XCTAssertTrue(r1 === s3)
        XCTAssertTrue(r2 === s2)
        XCTAssertTrue(r3 === s1)
        XCTAssertNil(r4)

        pool.put(s1, in: t1.slot)
        pool.removeAll()
        XCTAssertNil(pool.take(7).surface)
    }
}
