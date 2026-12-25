import Foundation
import LoomGeometry
import XCTest
@testable import LoomUI

final class SoftwarePictureRowTests: XCTestCase {
    func testLevelsRoundLikeTheStandardLibrary() {
        for step in -40...8240 {
            let value = Double(step) / 32
            for near in [value.nextDown, value, value.nextUp] {
                XCTAssertEqual(LoomPixelGrid.levels(SIMD4<Double>(repeating: near)), SIMD4(repeating: UInt8(max(0, min(255, near.rounded())))))
            }
            let near = Float(value)
            XCTAssertEqual(LoomPixelGrid.levels(SIMD4<Float>(repeating: near)), SIMD4(repeating: UInt8(max(0, min(255, near.rounded())))))
        }
        XCTAssertEqual(LoomPixelGrid.levels(SIMD4<Double>(200, 10.5, -90, 100.25)), SIMD4(100, 11, 0, 100))
        XCTAssertEqual(LoomPixelGrid.levels(SIMD4<Float>(.infinity, -.infinity, .nan, 1e9)), SIMD4(255, 0, 255, 255))
    }

    private func noise(_ width: Int, _ height: Int, padding: Int = 0, seed: UInt32) -> LoomPixelGrid {
        var state = seed, pixels: [UInt8] = []
        for y in 0 ..< height {
            for x in 0 ..< width {
                state = state &* 1_664_525 &+ 1_013_904_223
                let alpha = y % 3 == 0 || x % 5 == 0 ? 255 : Int(state >> 24)
                pixels += [0, 8, 16].map { UInt8(Int(UInt8(truncatingIfNeeded: state >> $0)) * alpha / 255) } + [UInt8(alpha)]
            }
            pixels += [UInt8](repeating: 77, count: padding)
        }
        return LoomPixelGrid(width: width, height: height, bytesPerRow: width * 4 + padding, pixels: pixels)
    }

    private func scaled(_ grid: LoomPixelGrid, columns: [LoomPixelTaps], rows: [LoomPixelTaps]) -> [[UInt8]] {
        rows.map { down in
            columns.flatMap { across -> [UInt8] in
                let levels = (0 ..< 4).map { channel -> UInt8 in
                    var sum = 0.0
                    for (column, weight) in across.weights.enumerated() {
                        var part = 0.0
                        for (row, share) in down.weights.enumerated() {
                            part += Double(grid.pixels[(down.first + row) * grid.bytesPerRow + (across.first + column) * 4 + channel]) * share
                        }
                        sum += part * weight
                    }
                    return UInt8(max(0, min(255, sum.rounded())))
                }
                return levels.map { min($0, levels[3]) }
            }
        }
    }

    private func taps(_ count: Int, from length: Int, quality: LoomPictureDrawing.Quality) -> [LoomPixelTaps] {
        let step = Double(length) / Double(count)
        return (0 ..< count).map { LoomPixelTaps(at: step / 2 + Double($0) * step, step: step, count: length, quality: quality) }
    }

    func testScaledPicturesAreTheWeightedSumsOfTheirPixels() {
        let grid = noise(24, 18, padding: 12, seed: 7)
        for quality in [LoomPictureDrawing.Quality.medium, .high] {
            for (width, height) in [(24, 18), (19, 14), (12, 9), (7, 5), (1, 1), (60, 18), (24, 45), (31, 7)] {
                let columns = taps(width, from: 24, quality: quality), rows = taps(height, from: 18, quality: quality)
                XCTAssertEqual(grid.resampled(columns: columns, rows: rows).pixels, scaled(grid, columns: columns, rows: rows).flatMap { $0 }, "\(width) \(height) \(quality)")
            }
        }
    }

    #if LOOM_PORTABLE
    func testASmallerPictureIsCopiedToItsPlace() throws {
        let grid = noise(40, 30, seed: 11), image = try XCTUnwrap(grid.image)
        for (width, height) in [(32, 24), (20, 15), (13, 30), (7, 4)] {
            var drawing = LoomPictureDrawing(size: CGSize(width: 50, height: 40))
            let rect = CGRect(x: 5, y: 3, width: CGFloat(width), height: CGFloat(height))
            drawing.draw(image, in: rect, quality: .medium, blend: .copy)
            let picture = try XCTUnwrap(LoomSoftwarePicture(drawing, grid: LoomPixelGrid.init)), top = 40 - 3 - height
            var expected = [[UInt8]](repeating: [UInt8](repeating: 0, count: 200), count: 40)
            for (y, row) in scaled(grid, columns: taps(width, from: 40, quality: .medium), rows: taps(height, from: 30, quality: .medium)).enumerated() {
                expected[top + y].replaceSubrange(20 ..< 20 + width * 4, with: row)
            }
            XCTAssertEqual((0 ..< 40).map { Array(picture.pixels[$0 * picture.bytesPerRow ..< $0 * picture.bytesPerRow + 200]) }, expected, "\(width) \(height)")
            let base = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 40)
            let sampler = try XCTUnwrap(LoomPixelSampler(grid, in: rect, quality: .medium, place: base.inverted(), visible: CGRect(x: 5, y: CGFloat(top), width: CGFloat(width), height: CGFloat(height))))
            XCTAssertTrue(sampler.isCopied)
            let outside: [(Range<Int>, Int)] = [(4 ..< 6, top), (5 ..< 5 + width * 2, top), (5 ..< 6, top - 2), (5 ..< 6, top + height + 1)]
            for (columns, y) in outside { XCTAssertNil(sampler.row(columns, y: y)) }
        }
    }

    func testEveryPixelIsMixedByItsBlend() throws {
        let under = noise(16, 9, seed: 3), over = noise(16, 9, padding: 4, seed: 5), below = try XCTUnwrap(under.image), above = try XCTUnwrap(over.image)
        let blends: [LoomPictureDrawing.Blend] = [.normal, .copy, .sourceIn, .destinationIn]
        for (blend, opacity, isOpaque) in blends.flatMap({ blend in [(blend, 1, false), (blend, 1, true), (blend, 0.5, false)] as [(LoomPictureDrawing.Blend, Float, Bool)] }) {
            var drawing = LoomPictureDrawing(size: CGSize(width: 16, height: 9), isOpaque: isOpaque)
            drawing.draw(below, in: drawing.bounds, blend: .copy)
            drawing.draw(above, in: drawing.bounds, blend: blend, opacity: CGFloat(opacity))
            let picture = try XCTUnwrap(LoomSoftwarePicture(drawing, grid: LoomPixelGrid.init))
            for y in 0 ..< 9 {
                for x in 0 ..< 16 {
                    var bottom = under.pixel(x, y)
                    let top = over.pixel(x, y) * opacity
                    if isOpaque { bottom.w = 1 }
                    for channel in 0 ..< 4 {
                        let mixed: Float
                        switch blend {
                        case .normal: mixed = top[channel] + bottom[channel] * (1 - top.w)
                        case .sourceIn: mixed = top[channel] * bottom.w
                        case .destinationIn: mixed = bottom[channel] * top.w
                        default: mixed = top[channel]
                        }
                        let expected = isOpaque && channel == 3 ? 255 : UInt8(max(0, min(255, (mixed * 255).rounded())))
                        XCTAssertEqual(picture.pixels[y * picture.bytesPerRow + x * 4 + channel], expected, "\(blend) \(opacity) \(isOpaque) \(x) \(y) \(channel)")
                    }
                }
            }
        }
    }
    #endif

    func testRowsOfAGradientHoldTheColorOfEveryPixel() throws {
        let colors = [SIMD4<Float>(1, 0.2, 0, 1), SIMD4<Float>(0, 0.4, 1, 0.5), SIMD4<Float>(0.3, 0.9, 0.1, 1)]
        for (end, place) in [(CGPoint(x: 0, y: 12), CGAffineTransform.identity), (CGPoint(x: 9, y: 12), .identity), (CGPoint(x: 0, y: 12), CGAffineTransform(a: 1, b: 0.5, c: 0, d: 1, tx: 0, ty: 0))] {
            let ramp = try XCTUnwrap(LoomLinearRamp(colors, from: .zero, to: end, place: place))
            for y in 0 ..< 14 {
                var row = [SIMD4<Float>](repeating: .zero, count: 10)
                ramp.fill(&row, columns: 2 ..< 12, y: y, opacity: 0.5)
                XCTAssertEqual(row, (2 ..< 12).map { ramp.color(x: $0, y: y) * 0.5 })
            }
        }
    }

    func testRowsOfAnEllipseCountTheSamplesOfEveryPixel() throws {
        let rect = CGRect(x: 1.5, y: 2, width: 17, height: 11)
        let coverage = try XCTUnwrap(LoomShapeCoverage(.ellipse(rect), transform: CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)))
        let columns = coverage.columns(in: 24)
        var row = coverage.row(over: columns)
        for y in coverage.rows(in: 16) {
            coverage.fill(&row, columns: columns, y: y)
            for (index, x) in columns.enumerated() {
                func holds(_ dx: Double, _ dy: Double) -> Bool {
                    let across = (Double(x) + dx - 10) / 8.5, down = (Double(y) + dy - 7.5) / 5.5
                    return across * across + down * down <= 1
                }
                var hits = 0
                for part in 0..<64 where holds((Double(part % 8) + 0.5) / 8, (Double(part / 8) + 0.5) / 8) { hits += 1 }
                let isInside = holds(0, 0) && holds(1, 0) && holds(0, 1) && holds(1, 1)
                XCTAssertEqual(row.values[index], isInside ? 1 : Float(hits) / 64, "\(x) \(y)")
            }
        }
    }

    func testSmallAndReflectedEllipsesMatchTheSampleGrid() throws {
        let transforms = [
            CGAffineTransform.identity,
            CGAffineTransform(a: -1.5, b: 0, c: 0, d: 0.75, tx: 10.25, ty: 0.5),
            CGAffineTransform(a: 0.5, b: 0, c: 0, d: -2, tx: 0.25, ty: 8.75),
            CGAffineTransform(a: 1, b: 0.25, c: -0.5, d: 1, tx: 1.5, ty: 0)
        ]
        let rects = [
            CGRect(x: 0.2, y: 0.3, width: 0.6, height: 0.4),
            CGRect(x: -1.25, y: 1.3, width: 9.75, height: 0.25),
            CGRect(x: 0.75, y: -0.5, width: 7.5, height: 6.25)
        ]
        for transform in transforms {
            let inverse = transform.inverted()
            for rect in rects {
                let shape = LoomShapeCoverage.Shape.ellipse(rect)
                let coverage = try XCTUnwrap(LoomShapeCoverage(shape, transform: transform))
                let columns = coverage.columns(in: 12)
                var row = coverage.row(over: columns)
                for y in coverage.rows(in: 10) {
                    coverage.fill(&row, columns: columns, y: y)
                    for (index, x) in columns.enumerated() {
                        var hits = 0
                        for sample in 0..<64 {
                            let dx = (CGFloat(sample % 8) + 0.5) / 8, dy = (CGFloat(sample / 8) + 0.5) / 8
                            if shape.contains(CGPoint(x: CGFloat(x) + dx, y: CGFloat(y) + dy).applying(inverse)) { hits += 1 }
                        }
                        XCTAssertEqual(row.values[index], Float(hits) / 64, "\(rect) \(transform) \(x) \(y)")
                    }
                }
            }
        }
    }

    func testRowsOfARectShareTheEdges() throws {
        let coverage = try XCTUnwrap(LoomShapeCoverage(.rect(CGRect(x: 1.25, y: 0.5, width: 2.5, height: 2)), transform: CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0)))
        let columns = coverage.columns(in: 8)
        var row = coverage.row(over: columns), rows: [[Float]] = []
        for y in coverage.rows(in: 8) {
            coverage.fill(&row, columns: columns, y: y)
            rows.append(row.values)
        }
        XCTAssertEqual(rows, [[0.375, 0.5, 0.375], [0.75, 1, 0.75], [0.375, 0.5, 0.375]])
    }

    func testTranslatedPictureReadsPaddedRowsAndLimitsColorToAlpha() throws {
        let pixels: [UInt8] = [
            80, 35, 80, 80, 10, 20, 30, 40, 255, 255, 255, 0,
            0, 0, 0, 0, 245, 50, 201, 255, 255, 255, 255, 0
        ]
        var overAlpha = pixels
        overAlpha[0] = 140
        overAlpha[2] = 91
        overAlpha[13] = 45
        let rect = CGRect(x: 0, y: 0, width: 2, height: 2)
        let visible = rect.offsetBy(dx: 4, dy: 3)
        let place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -4, ty: 5)
        let expected: [SIMD4<UInt8>] = [SIMD4(80, 35, 80, 80), SIMD4(10, 20, 30, 40), .zero, SIMD4(245, 50, 201, 255)]
        for bytes in [pixels, overAlpha] {
            let grid = LoomPixelGrid(width: 2, height: 2, bytesPerRow: 12, pixels: bytes)
            XCTAssertEqual(grid.colorsFitAlpha, bytes == pixels)
            let sampler = try XCTUnwrap(LoomPixelSampler(grid, in: rect, quality: .high, place: place, visible: visible))
            for (index, pixel) in expected.enumerated() {
                let x = 4 + index % 2, y = 3 + index / 2
                XCTAssertEqual(sampler.row(x ..< x + 1, y: y).map(Array.init), [pixel.x, pixel.y, pixel.z, pixel.w])
                XCTAssertEqual(sampler.color(x: x, y: y), SIMD4<Float>(pixel) / 255)
            }
        }
    }

    func testSameSizePictureStillFiltersAndReflects() throws {
        let grid = LoomPixelGrid(width: 2, height: 1, bytesPerRow: 8, pixels: [20, 60, 80, 100, 100, 120, 140, 200])
        let rect = CGRect(x: 0, y: 0, width: 2, height: 1)
        for (a, tx, first, second) in [(1.0, 0.5, 60, 100), (-1.0, 2.0, 100, 20)] {
            let place = CGAffineTransform(a: a, b: 0, c: 0, d: -1, tx: tx, ty: 1)
            let sampler = try XCTUnwrap(LoomPixelSampler(grid, in: rect, quality: .high, place: place, visible: rect))
            let row = try XCTUnwrap(sampler.row(0 ..< 2, y: 0).map(Array.init))
            XCTAssertEqual([row[0], row[4]], [UInt8(first), UInt8(second)])
        }
    }

    func testAPictureAtItsOwnSizeKeepsItsPixels() {
        let pixels: [UInt8] = [10, 20, 30, 40, 200, 100, 50, 80, 0, 0, 0, 0, 255, 254, 253, 255]
        let grid = LoomPixelGrid(width: 2, height: 2, bytesPerRow: 8, pixels: pixels)
        let taps = (0..<2).map { LoomPixelTaps(at: Double($0) + 0.5, step: 1, count: 2, quality: .high) }
        XCTAssertEqual(grid.resampled(columns: taps, rows: taps).pixels, [10, 20, 30, 40, 80, 80, 50, 80, 0, 0, 0, 0, 255, 254, 253, 255])
    }
}
