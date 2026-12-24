import Foundation
import LoomGeometry
import XCTest
@testable import LoomUI

final class SoftwarePictureRowTests: XCTestCase {
    func testLevelsRoundLikeTheStandardLibrary() {
        for step in -40...8240 {
            let value = Double(step) / 32
            for near in [value.nextDown, value, value.nextUp] { XCTAssertEqual(Double(LoomPixelGrid.level(near)), max(0, min(255, near.rounded()))) }
            XCTAssertEqual(Float(LoomPixelGrid.level(Float(value))), max(0, min(255, Float(value).rounded())))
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
                XCTAssertEqual(sampler.bytes(x: x, y: y), pixel)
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
            XCTAssertEqual(sampler.bytes(x: 0, y: 0).x, UInt8(first))
            XCTAssertEqual(sampler.bytes(x: 1, y: 0).x, UInt8(second))
        }
    }

    func testAPictureAtItsOwnSizeKeepsItsPixels() {
        let pixels: [UInt8] = [10, 20, 30, 40, 200, 100, 50, 80, 0, 0, 0, 0, 255, 254, 253, 255]
        let grid = LoomPixelGrid(width: 2, height: 2, bytesPerRow: 8, pixels: pixels)
        let taps = (0..<2).map { LoomPixelTaps(at: Double($0) + 0.5, step: 1, count: 2, quality: .high) }
        XCTAssertEqual(grid.resampled(columns: taps, rows: taps).pixels, [10, 20, 30, 40, 80, 80, 50, 80, 0, 0, 0, 0, 255, 254, 253, 255])
    }
}
