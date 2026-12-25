#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class BitmapContextTests: XCTestCase {
    private let page = CGRect(x: 0, y: 0, width: 8, height: 4)

    private func context(_ height: Int = 4) throws -> LoomDrawingContext { try XCTUnwrap(LoomRasterSpace.context(width: 8, height: height)) }

    private func alphas(_ context: LoomDrawingContext) throws -> [[Int]] {
        let grid = try XCTUnwrap(context.makeImage().flatMap { LoomPixelGrid($0) })
        return (0 ..< grid.height).map { y in (0 ..< grid.width).map { Int(grid.bytes($0, y).w) } }
    }

    private func filled(_ height: Int = 4, _ clip: (LoomDrawingContext) -> Void) throws -> [[Int]] {
        let context = try context(height)
        clip(context)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        return try alphas(context)
    }

    private func full(_ row: Int...) -> [Int] { row.map { $0 * 255 } }

    func testTheClipOfSeveralRectsIsTheirUnion() throws {
        let context = try context()
        context.clip(to: [CGRect(x: 0, y: 0, width: 2, height: 2), CGRect(x: 1, y: 1, width: 4.5, height: 2)])
        XCTAssertEqual(context.boundingBoxOfClipPath, CGRect(x: 0, y: 0, width: 5.5, height: 3))
        context.fill(page)
        XCTAssertEqual(try alphas(context), [full(0, 0, 0, 0, 0, 0, 0, 0), [0, 255, 255, 255, 255, 128, 0, 0], [255, 255, 255, 255, 255, 128, 0, 0], full(1, 1, 0, 0, 0, 0, 0, 0)])
    }

    func testRectsThatMeetInsideAPixelLeaveNoSeam() throws {
        let rects = [CGRect(x: 0, y: 0, width: 2.5, height: 1), CGRect(x: 2.5, y: 0, width: 2.7, height: 1)]
        for clip in [{ $0.clip(to: rects) }, { $0.addRects(rects); $0.clip(using: .evenOdd) }] as [(LoomDrawingContext) -> Void] {
            XCTAssertEqual(try filled(1, clip), [[255, 255, 255, 255, 255, 51, 0, 0]])
        }
    }

    func testAnEvenOddClipLeavesOutWhatTwoRectsShare() throws {
        let rects = [CGRect(x: 0, y: 0, width: 4, height: 3), CGRect(x: 2, y: 1, width: 4.5, height: 3)]
        XCTAssertEqual(try filled { $0.addRects(rects); $0.clip(using: .evenOdd) }, [[0, 0, 255, 255, 255, 255, 128, 0], [255, 255, 0, 0, 255, 255, 128, 0], [255, 255, 0, 0, 255, 255, 128, 0], full(1, 1, 1, 1, 0, 0, 0, 0)])
        XCTAssertEqual(try filled { $0.addRects(rects); $0.clip(using: .winding) }[1], [255, 255, 255, 255, 255, 255, 128, 0])
    }

    func testAClipWithoutRectsChangesNothingAndAnEmptyRectHidesAll() throws {
        let all = [[Int]](repeating: full(1, 1, 1, 1, 1, 1, 1, 1), count: 4), none = [[Int]](repeating: full(0, 0, 0, 0, 0, 0, 0, 0), count: 4)
        XCTAssertEqual(try filled { $0.clip(to: []) }, all)
        XCTAssertEqual(try filled { $0.clip(using: .evenOdd) }, all)
        XCTAssertEqual(try filled { $0.clip(to: CGRect.null) }, all)
        XCTAssertEqual(try filled { $0.clip(to: CGRect(x: 1, y: 0, width: 0, height: 2)) }, none)
        XCTAssertEqual(try filled { $0.addRect(CGRect(x: 2, y: 0, width: 0, height: 1)); $0.clip(using: .evenOdd) }, none)
        let apart = try context()
        for x in [1, 5] { apart.clip(to: CGRect(x: x, y: 0, width: 2, height: 2)) }
        XCTAssertTrue(apart.boundingBoxOfClipPath.isNull)
    }

    func testARoundPathCutsTheCornersOfTheClip() throws {
        let round = LoomShapePath(roundedRect: page, cornerWidth: 2, cornerHeight: 2, transform: nil)
        let circle = try XCTUnwrap(LoomShapeCoverage(.roundedRect(page, 2), transform: .identity))
        let exact = LoomShapeCoverage.joined([circle], evenOdd: false, width: 8, height: 4)
        let rows = try filled { context in
            context.addPath(round)
            context.clip()
            XCTAssertEqual(context.boundingBoxOfClipPath, page)
        }
        for (alpha, part) in zip(rows.joined(), exact) { XCTAssertEqual(Double(alpha) / 255, Double(part), accuracy: 0.04) }
        XCTAssertLessThan(rows[0][0], 140)
    }

    func testTheRuleDecidesAboutAPathInsideAPath() throws {
        var frame = LoomShapePath(roundedRect: page, cornerWidth: 0, cornerHeight: 0, transform: nil)
        frame.add(rect: CGRect(x: 2, y: 1, width: 4, height: 2))
        XCTAssertEqual(try filled { $0.addPath(frame); $0.clip() }[1], full(1, 1, 1, 1, 1, 1, 1, 1))
        XCTAssertEqual(try filled { $0.addPath(frame); $0.clip(using: .evenOdd) }[1], full(1, 1, 0, 0, 0, 0, 1, 1))
    }

    func testALayerIsLaidOverThePageAsOnePicture() throws {
        let context = try context(1)
        context.saveGState()
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        context.clip(to: CGRect(x: 0, y: 0, width: 5.5, height: 1))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.fill(page)
        context.saveGState()
        context.setBlendMode(.destinationIn)
        context.setFillColor(LoomColor(red: 0, green: 0, blue: 0, alpha: 0.5))
        context.fill(page)
        context.endTransparencyLayer()
        context.fill(CGRect(x: 4, y: 0, width: 1, height: 1))
        XCTAssertEqual(try alphas(context), [[255, 255, 128, 128, 255, 64, 0, 0]])
        context.restoreGState()
        context.fill(CGRect(x: 7, y: 0, width: 1, height: 1))
        XCTAssertEqual(try alphas(context), [[255, 255, 128, 128, 255, 64, 0, 255]])
        context.endTransparencyLayer()
        XCTAssertEqual(try alphas(context), [[255, 255, 128, 128, 255, 64, 0, 255]])
    }

    func testTheTransformOfTheContextIsTheOneItsUserMade() throws {
        let context = try context()
        XCTAssertEqual(context.ctm, .identity)
        context.translateBy(x: 0, y: 4)
        context.scaleBy(x: 2, y: -2)
        XCTAssertEqual(context.ctm, CGAffineTransform(a: 2, b: 0, c: 0, d: -2, tx: 0, ty: 4))
    }

    func testFillsAndClipsDropThePathThatWasBegun() throws {
        let rest = full(1, 1, 1, 1, 1, 1, 1, 1)
        for drop in [{ $0.fill(CGRect(x: 7, y: 0, width: 1, height: 1)) }, { $0.clip(to: CGRect(x: 0, y: 0, width: 8, height: 1)) }] as [(LoomDrawingContext) -> Void] {
            XCTAssertEqual(try filled(1) { $0.addRect(CGRect(x: 1, y: 0, width: 2, height: 1)); drop($0); $0.clip(using: .winding) }, [rest])
        }
    }

    func testAPathKeepsThePlaceWhereItWasBegun() throws {
        let context = try context(1)
        context.addRect(CGRect(x: 1, y: 0, width: 2, height: 1))
        context.saveGState()
        context.translateBy(x: 3, y: 0)
        context.restoreGState()
        context.translateBy(x: 3, y: 0)
        context.clip(using: .winding)
        XCTAssertEqual(context.boundingBoxOfClipPath, CGRect(x: -2, y: 0, width: 2, height: 1))
        context.fill(CGRect(x: -3, y: 0, width: 8, height: 1))
        XCTAssertEqual(try alphas(context), [full(0, 1, 1, 0, 0, 0, 0, 0)])
    }

    func testARestoredStateBringsBackTheClipTheColorAndTheScale() throws {
        let context = try context()
        context.saveGState()
        context.scaleBy(x: 2, y: 2)
        context.concatenate(CGAffineTransform(translationX: 1, y: 0))
        context.setFillColor(LoomColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        context.clip(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        context.fill(page)
        XCTAssertEqual(try alphas(context), [full(0, 0, 0, 0, 0, 0, 0, 0), full(0, 0, 0, 0, 0, 0, 0, 0), [0, 0, 128, 128, 0, 0, 0, 0], [0, 0, 128, 128, 0, 0, 0, 0]])
        context.restoreGState()
        XCTAssertEqual(context.boundingBoxOfClipPath, page)
        context.fill(page)
        XCTAssertEqual(try alphas(context), [[Int]](repeating: full(1, 1, 1, 1, 1, 1, 1, 1), count: 4))
    }

    func testWithoutAntialiasingEveryTouchedPixelIsWhole() throws {
        for (from, to, row) in [(1.25, 3.25, full(0, 1, 1, 1, 0, 0, 0, 0)), (1.75, 3.75, full(0, 1, 1, 1, 0, 0, 0, 0)), (1.4, 1.6, full(0, 1, 0, 0, 0, 0, 0, 0))] {
            let rect = CGRect(x: from, y: 0, width: to - from, height: 1), context = try context(1)
            context.setShouldAntialias(false)
            context.fill(rect)
            XCTAssertEqual(try alphas(context), [row])
            XCTAssertEqual(try filled(1) { $0.setShouldAntialias(false); $0.clip(to: rect); $0.setShouldAntialias(true) }, [row])
            XCTAssertEqual(try filled(1) { $0.setShouldAntialias(false); $0.clip(to: [rect]); $0.setShouldAntialias(true) }, [row])
        }
    }

    func testTheContextCanRefuseAntialiasingWhateverTheStateAsks() throws {
        let rect = CGRect(x: 1.25, y: 0, width: 2, height: 1), context = try context(1)
        context.setAllowsAntialiasing(false)
        context.saveGState()
        context.fill(rect)
        XCTAssertEqual(try alphas(context), [full(0, 1, 1, 1, 0, 0, 0, 0)])
        context.setAllowsAntialiasing(true)
        context.restoreGState()
        context.fill(CGRect(x: 5.5, y: 0, width: 1, height: 1))
        XCTAssertEqual(try alphas(context), [[0, 255, 255, 255, 0, 128, 128, 0]])
    }

    func testAnImageKeepsWhatWasDrawnBeforeIt() throws {
        let context = try context(1)
        context.setFillColor(LoomColor(red: 1, green: 0.4, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let image = try XCTUnwrap(context.makeImage().flatMap { LoomPixelGrid($0) })
        context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        XCTAssertEqual([image.bytes(0, 0), image.bytes(1, 0)], [SIMD4(0, 102, 255, 255), .zero])
        XCTAssertNil(LoomRasterSpace.context(width: 0, height: 4))
    }

    private func picture(_ rows: [[SIMD4<UInt8>]]) throws -> LoomPixelImage {
        try XCTUnwrap(LoomPixelGrid(width: rows[0].count, height: rows.count, bytesPerRow: rows[0].count * 4, pixels: rows.joined().flatMap { [$0.x, $0.y, $0.z, $0.w] }).image)
    }

    private func colors(_ context: LoomDrawingContext) throws -> [[SIMD4<UInt8>]] {
        let grid = try XCTUnwrap(context.makeImage().flatMap { LoomPixelGrid($0) })
        return (0 ..< grid.height).map { y in (0 ..< grid.width).map { grid.bytes($0, y) } }
    }

    private let blue = SIMD4<UInt8>(255, 0, 0, 255), green = SIMD4<UInt8>(0, 255, 0, 255), red = SIMD4<UInt8>(0, 0, 255, 255), none = SIMD4<UInt8>.zero

    func testClearEmptiesOnlyItsRectInTheMovedAndScaledSpace() throws {
        let context = try context()
        context.fill(page)
        context.saveGState()
        context.translateBy(x: 2, y: 1)
        context.scaleBy(x: 2, y: 1)
        context.clear(CGRect(x: 0, y: 0, width: 1.25, height: 1))
        context.restoreGState()
        let all = full(1, 1, 1, 1, 1, 1, 1, 1)
        XCTAssertEqual(try alphas(context), [all, all, [255, 255, 0, 0, 128, 255, 255, 255], all])
    }

    func testClearStaysInsideTheClip() throws {
        let row = try filled(1) { $0.fill(page); $0.clip(to: [CGRect(x: 1, y: 0, width: 2, height: 1), CGRect(x: 4, y: 0, width: 1.5, height: 1)]); $0.clear(page); $0.clip(to: .zero) }
        XCTAssertEqual(row, [[255, 0, 0, 255, 0, 128, 255, 255]])
    }

    func testClearLooksAtNeitherTheColorNorTheBlendMode() throws {
        let context = try context(1)
        context.fill(page)
        context.setFillColor(LoomColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        context.setBlendMode(.destinationIn)
        context.clear(CGRect(x: 0, y: 0, width: 3, height: 1))
        XCTAssertEqual(try alphas(context), [full(0, 0, 0, 1, 1, 1, 1, 1)])
    }

    func testAPictureStandsUprightAndTurnsOverInAFlippedSpace() throws {
        let image = try picture([[blue, green], [red, none]])
        let upright = try context(2)
        upright.draw(image, in: CGRect(x: 1, y: 0, width: 2, height: 2))
        XCTAssertEqual(try colors(upright).map { Array($0[0 ..< 4]) }, [[none, blue, green, none], [none, red, none, none]])
        let flipped = try context(2)
        flipped.translateBy(x: 0, y: 2)
        flipped.scaleBy(x: 1, y: -1)
        flipped.draw(image, in: CGRect(x: 1, y: 0, width: 2, height: 2))
        XCTAssertEqual(try colors(flipped).map { Array($0[0 ..< 4]) }, [[none, red, none, none], [none, blue, green, none]])
    }

    func testAPictureKeepsWhatLiesUnderItAndStaysInsideTheClip() throws {
        let context = try context(1), half = SIMD4<UInt8>(0, 0, 128, 128)
        context.setFillColor(LoomColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        context.clip(to: CGRect(x: 1, y: 0, width: 2, height: 1))
        context.draw(try picture([[half, half, half, half]]), in: CGRect(x: 0, y: 0, width: 4, height: 1))
        XCTAssertEqual(try colors(context)[0][0 ..< 4], [blue, SIMD4(127, 0, 128, 255), half, none])
    }

    func testACropShowsThePartOfThePictureThatLiesInTheContext() throws {
        let image = try picture([[blue, blue, blue], [blue, green, red], [blue, blue, blue]])
        let part = try XCTUnwrap(LoomRaster.image(in: CGRect(x: 0, y: 0, width: 2, height: 1), scale: 1, flipped: false) { context in
            context.clear(CGRect(x: 0, y: 0, width: 2, height: 1))
            context.interpolationQuality = .high
            context.setBlendMode(.normal)
            context.draw(image, in: CGRect(x: -1, y: -1, width: 3, height: 3))
        })
        let grid = try XCTUnwrap(LoomPixelGrid(part))
        XCTAssertEqual([grid.width, grid.height], [2, 1])
        XCTAssertEqual([grid.bytes(0, 0), grid.bytes(1, 0)], [green, red])
    }

    func testTheQualityAndTheBlendModeBelongToTheSavedState() throws {
        let context = try context(1), image = try picture([[blue, red]]), wide = CGRect(x: 0, y: 0, width: 8, height: 1)
        XCTAssertEqual(context.interpolationQuality, .automatic)
        context.saveGState()
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(image, in: wide)
        XCTAssertEqual(try colors(context)[0], [blue, blue, blue, blue, red, red, red, red])
        context.setFillColor(LoomColor(red: 0, green: 0, blue: 0, alpha: 0))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(try colors(context)[0][0], none)
        context.restoreGState()
        XCTAssertEqual(context.interpolationQuality, .automatic)
        context.setFillColor(LoomColor(red: 0, green: 0, blue: 0, alpha: 0))
        context.fill(wide)
        XCTAssertEqual(try colors(context)[0][1], blue)
        context.draw(image, in: wide)
        XCTAssertNotEqual(try colors(context)[0][3], blue)
    }

    func testARoundedClipCutsTheCornersAndHoldsInsideAnotherClip() throws {
        let cut = try filled { $0.clip(to: CGRect(x: 1, y: 0, width: 4, height: 4), cornerRadius: 2) }
        XCTAssertEqual(cut, cut.reversed())
        XCTAssertEqual(cut.map { [$0[0], $0[2], $0[3], $0[5]] }[1], full(0, 1, 1, 0))
        XCTAssertEqual(cut[0][1], cut[0][4])
        XCTAssertTrue((1 ..< cut[1][1]).contains(cut[0][1]))
        XCTAssertEqual(try filled { $0.clip(to: CGRect(x: 1, y: 0, width: 4, height: 4), cornerRadius: 200) }, cut)
        XCTAssertEqual(try filled { $0.clip(to: CGRect(x: 1, y: 0, width: 4, height: 4), cornerRadius: 0) }[0], full(0, 1, 1, 1, 1, 0, 0, 0))
        let inner = try filled { $0.clip(to: CGRect(x: 1, y: 0, width: 4, height: 4), cornerRadius: 2); $0.clip(to: CGRect(x: 0, y: 0, width: 2, height: 4)) }
        XCTAssertEqual(inner, cut.map { Array($0[0 ..< 2]) + full(0, 0, 0, 0, 0, 0) })
    }

    func testAMaskInsideATransparencyLayerLeavesWhatLiesUnderIt() throws {
        let context = try context(1), half = SIMD4<UInt8>(0, 0, 0, 128), mask = try picture([[half, none, half, half]])
        context.setFillColor(LoomColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 1))
        context.transparencyLayer {
            context.setFillColor(LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 1))
            context.setBlendMode(.destinationIn)
            context.translateBy(x: 1, y: 0)
            context.draw(mask, in: CGRect(x: -1, y: 0, width: 4, height: 1))
        }
        XCTAssertEqual(try colors(context)[0][0 ..< 5], [SIMD4(127, 0, 128, 255), blue, SIMD4(0, 0, 128, 128), SIMD4(0, 0, 128, 128), none])
        context.fill(CGRect(x: 7, y: 0, width: 1, height: 1))
        XCTAssertEqual(try colors(context)[0][7], blue)
    }

    func testAClipCutsATransparencyLayerOnce() throws {
        let row = try filled(1) { context in
            context.clip(to: CGRect(x: 0, y: 0, width: 2.5, height: 1))
            context.transparencyLayer { context.fill(page) }
            context.clip(to: .zero)
        }
        XCTAssertEqual(row, [[255, 255, 128, 0, 0, 0, 0, 0]])
        let scaled = try context()
        scaled.scaleBy(x: 2, y: -2)
        XCTAssertEqual(scaled.scale, 2)
    }
}
#endif
