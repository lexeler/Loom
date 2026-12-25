@testable import Loom3D
import Foundation
import XCTest

final class SceneVignetteRasterTests: XCTestCase {
    func testInvalidAndDisabledRequestsDoNotWrite() {
        let original: [UInt8] = [1, 2, 3, 4]
        for (w, h) in [(0, 1), (-1, 1), (Int.max, Int.max), (16385, 1), (2, 1)] {
            var pixels = original
            XCTAssertFalse(SceneVignette3D.apply(1, width: w, height: h, pixels: &pixels))
            XCTAssertEqual(pixels, original)
        }
        for strength: Float in [0, -1, .nan, .infinity, -.infinity] {
            var pixels = original
            XCTAssertFalse(SceneVignette3D.apply(strength, width: 1, height: 1, pixels: &pixels))
            XCTAssertEqual(pixels, original)
        }
        XCTAssertEqual(SceneVignette3D.intensity(2), 1)
        XCTAssertEqual(SceneVignette3D.intensity(1, linear: true), 0)
        XCTAssertEqual(SceneVignette3D.intensity(1, ascii: true), 0)
    }

    func testPremultipliedColorsAgainstIndependentScalarFormula() {
        for (w, h) in [(1, 1), (3, 3), (31, 23), (64, 48), (97, 129)] {
            var original = [UInt8]()
            for y in 0..<h {
                for x in 0..<w {
                    let a = (x * 19 + y * 31 + 97) % 256
                    original += [UInt8((x * 41 + y * 13) % (a+1)), UInt8((x * 23 + y * 7) % (a+1)),
                                 UInt8((x * 17 + y * 29) % (a+1)), UInt8(a)]
                }
            }
            for intensity: Float in [0.013, 0.25, 0.5, 1] {
                var pixels = original
                XCTAssertTrue(SceneVignette3D.apply(intensity, width: w, height: h, pixels: &pixels))
                for y in 0..<h {
                    for x in 0..<w {
                        let dx = (Double(x) + 0.5) / Double(w) - 0.5
                        let dy = ((Double(y) + 0.5) / Double(h) - 0.5) * 1.12
                        let t = min(1.0, max(0.0, (hypot(dx, dy) - 0.3) / 0.49))
                        let factor = 1 - Double(intensity) * t * t * (3 - 2 * t)
                        let at = (y*w+x)*4
                        XCTAssertEqual(pixels[at+3], original[at+3])
                        for c in at..<at+3 {
                            let expected = Int((Double(original[c]) * factor).rounded(.toNearestOrEven))
                            XCTAssertLessThanOrEqual(abs(Int(pixels[c])-expected), 1)
                            XCTAssertLessThanOrEqual(pixels[c], original[c])
                            XCTAssertLessThanOrEqual(pixels[c], pixels[at+3])
                        }
                    }
                }
            }
        }
    }

    func testKeptGainsFollowTheSizeAndTheStrength() {
        let gains = SceneVignette3D.Gains()
        for (width, height, strength) in [(8, 6, Float(0.5)), (8, 6, 0.5), (6, 8, 0.5), (6, 8, 1), (5, 7, 1), (31, 23, 0.25), (8, 6, 0.5)] {
            var kept = [UInt8](repeating: 200, count: width * height * 4), fresh = kept
            let original = kept
            XCTAssertTrue(SceneVignette3D.apply(strength, width: width, height: height, pixels: &kept, gains: gains))
            XCTAssertTrue(SceneVignette3D.apply(strength, width: width, height: height, pixels: &fresh))
            XCTAssertEqual(kept, fresh, "\(width) × \(height), \(strength)")
            XCTAssertNotEqual(kept, original)
            XCTAssertEqual(gains.bytes, (width + 1) / 2 * ((height + 1) / 2) * 4)
        }
        gains.clear()
        XCTAssertEqual(gains.bytes, 0)
    }
}
