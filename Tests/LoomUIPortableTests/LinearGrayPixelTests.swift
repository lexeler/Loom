import Foundation
import XCTest
@testable import LoomCore
@testable import LoomUI

final class LinearGrayPixelTests: XCTestCase {
    func testPremultipliedBGRAUsesLinearLightAndRetainsAlpha() {
        var pixels: [UInt8] = [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 0, 0, 128, 128, 32, 64, 96, 128]
        XCTAssertTrue(LoomLinearGray.convert(&pixels, width: 5, height: 1, row: 20))
        XCTAssertEqual(pixels, [130, 130, 130, 255, 220, 220, 220, 255, 70, 70, 70, 255, 65, 65, 65, 128, 72, 72, 72, 128])
    }

    func testPaddingAndNeutralOrTransparentPixelsStayUntouched() {
        let color: [UInt8] = [23, 184, 81, 192], gray: [UInt8] = [162, 162, 162, 192]
        let neutral: [UInt8] = [7, 7, 7, 50], transparent: [UInt8] = [11, 12, 13, 0], padding: [UInt8] = [1, 2, 3, 4]
        var pixels = color + neutral + padding + transparent + color
        XCTAssertTrue(LoomLinearGray.convert(&pixels, width: 2, height: 2, row: 12))
        XCTAssertEqual(pixels, gray + neutral + padding + transparent + gray)
    }

    func testIncompleteRowsDoNotPartiallyRewriteTheBuffer() {
        let initial: [UInt8] = [0, 0, 255, 255, 0, 255, 0, 255]
        for (width, height, row) in [(2, 2, 8), (2, 1, 4), (0, 1, 4), (1, 0, 4)] {
            var pixels = initial
            XCTAssertFalse(LoomLinearGray.convert(&pixels, width: width, height: height, row: row))
            XCTAssertEqual(pixels, initial)
        }
    }

    func testLinearLightMatchesAnIndependentReferenceAcrossAlphaLevels() {
        var pixels: [UInt8] = [], expected: [UInt8] = []
        func light(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        for a in 1...255 {
            for color in [(a, a / 3, 0), (a / 4, a, a / 2), (0, a / 5, a)] {
                let (r, g, b) = color
                let y = (0.2225 * light(Double(r) / Double(a)) + 0.7169 * light(Double(g) / Double(a))
                         + 0.0606 * light(Double(b) / Double(a)))
                let gray = UInt8(((y <= 0.0031308 ? 12.92 * y : 1.055 * pow(y, 1 / 2.4) - 0.055) * Double(a)).rounded())
                pixels += [UInt8(b), UInt8(g), UInt8(r), UInt8(a)]
                expected += [gray, gray, gray, UInt8(a)]
            }
        }
        let count = pixels.count
        XCTAssertTrue(LoomLinearGray.convert(&pixels, width: count / 4, height: 1, row: count))
        XCTAssertEqual(pixels, expected)
    }

    func testEveryColorGetsTheLevelOfTheExactFormula() {
        for alpha in [255, 254, 200, 128, 77, 20, 3, 2, 1] {
            let levels = Array(stride(from: 0, through: 40, by: alpha == 255 ? 1 : 8)) + Array(stride(from: 41, through: 255, by: alpha == 255 ? 6 : 19)) + [255]
            var pixels: [UInt8] = [], expected: [UInt8] = [], error: Float = 0
            for red in levels {
                for green in levels {
                    for blue in levels {
                        let (r, g, b, a) = (UInt8(red), UInt8(green), UInt8(blue), UInt8(alpha))
                        let gray = r == g && g == b ? r : LoomLinearGray.gray(r, g, b, a)
                        pixels += [b, g, r, a]
                        expected += [gray, gray, gray, a]
                        func light(_ v: UInt8) -> Float { LoomLinearGray.decode(min(1, Float(v) / Float(a))) }
                        let level = LoomLinearGray.encode(0.2225 * light(r) + 0.7169 * light(g) + 0.0606 * light(b)) * Float(a)
                        error = max(error, abs(LoomLinearGray.nearLevel(r, g, b, a) - level))
                    }
                }
            }
            XCTAssertLessThan(error, LoomLinearGray.nearMargin / 3, "\(alpha)")
            XCTAssertTrue(LoomLinearGray.convert(&pixels, width: levels.count, height: levels.count * levels.count, row: levels.count * 4))
            XCTAssertTrue(pixels == expected, "\(alpha)")
        }
    }

    func testNeighborsThatDifferInOneChannelGetTheirOwnLevel() {
        let first: [UInt8] = [40, 90, 180, 200], brighter: [UInt8] = [210, 250, 230, 200]
        for channel in 0..<4 {
            var second = first
            second[channel] = 255
            for colors in [[first, second, first], [second, first, second], [brighter, second, brighter]] {
                var pixels = Array(colors.joined())
                XCTAssertTrue(LoomLinearGray.convert(&pixels, width: 3, height: 1, row: 12))
                XCTAssertEqual(pixels, colors.flatMap { color -> [UInt8] in
                    let gray = LoomLinearGray.gray(color[2], color[1], color[0], color[3])
                    return [gray, gray, gray, color[3]]
                })
            }
        }
    }

    #if !canImport(CoreGraphics)
    func testPortableImageKeepsItsDimensionsStrideAndOriginalBytes() throws {
        let input: [UInt8] = [0, 0, 128, 128, 1, 2, 3, 4, 0, 255, 0, 255, 5, 6, 7, 8]
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 2, bytesPerRow: 8, pixels: input))
        let gray = LoomLinearGray.image(image)
        XCTAssertEqual(gray.width, 1)
        XCTAssertEqual(gray.height, 2)
        XCTAssertEqual(gray.bytesPerRow, 8)
        XCTAssertEqual(gray.pixels, [65, 65, 65, 128, 1, 2, 3, 4, 220, 220, 220, 255, 5, 6, 7, 8])
        XCTAssertEqual(image.pixels, input)
    }
    #endif
}
