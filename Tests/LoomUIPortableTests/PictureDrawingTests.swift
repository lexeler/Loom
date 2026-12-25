import Foundation
import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class PictureDrawingTests: XCTestCase {
    func testPixelsAreCountedAtTheScaleAndNeverReachZero() {
        let drawing = LoomPictureDrawing(size: CGSize(width: 10.4, height: 0), scale: 2)
        XCTAssertEqual(drawing.pixelWidth, 20)
        XCTAssertEqual(drawing.pixelHeight, 2)
        XCTAssertEqual(LoomPictureDrawing(size: CGSize(width: 4, height: 4), scale: 0).scale, 1)
    }

    func testAStepKeepsTheTransformItWasAddedWith() {
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.fill(drawing.bounds)
        drawing.mirror(horizontally: true)
        drawing.fillEllipse(drawing.bounds)
        XCTAssertEqual(drawing.steps.map(\.transform.a), [1, -1])
        XCTAssertEqual(CGPoint(x: 0, y: 3).applying(drawing.transform), CGPoint(x: 20, y: 3))
        drawing.mirror(vertically: true, about: CGPoint(x: 0, y: 4))
        XCTAssertEqual(CGPoint(x: 0, y: 3).applying(drawing.transform), CGPoint(x: 20, y: 5))
    }

    func testATurnedGradientLeavesTheTransformAsItWas() {
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.fillGradient([], in: drawing.bounds, degrees: 180)
        XCTAssertTrue(drawing.transform == .identity)
        guard case let .gradient(_, _, start, end) = drawing.steps[0].content else { return XCTFail() }
        let from = start.applying(drawing.steps[0].transform), to = end.applying(drawing.steps[0].transform)
        XCTAssertEqual(from.y, 10, accuracy: 0.001)
        XCTAssertEqual(to.y, 0, accuracy: 0.001)
    }

    func testAMaskAppliesToTheStepsAfterIt() throws {
        #if canImport(CoreGraphics)
        let image = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        #else
        let image = try XCTUnwrap(LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255]))
        #endif
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.fill(drawing.bounds)
        drawing.isolated { drawing in
            drawing.clip(to: drawing.bounds, mask: image, quality: .medium)
            drawing.fill(drawing.bounds)
            drawing.draw(image, in: drawing.bounds, blend: .softLight, opacity: 0.5)
        }
        drawing.fill(drawing.bounds)
        XCTAssertEqual(drawing.steps[0].masks, [])
        XCTAssertEqual(drawing.steps[1].masks, drawing.steps[2].masks)
        guard case .image(_, .medium)? = drawing.steps[2].masks.first?.shape else { return XCTFail() }
        XCTAssertEqual(drawing.steps[2].opacity, 0.5)
        XCTAssertEqual(drawing.steps[3].masks, [])
    }

    private func pixels(_ drawing: LoomPictureDrawing) throws -> (Int, Int) -> [UInt8] {
        let picture = try XCTUnwrap(LoomSoftwarePicture(drawing, grid: { image in
            #if canImport(CoreGraphics)
            return (image.dataProvider?.data as Data?).map { LoomPixelGrid(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: [UInt8]($0)) }
            #else
            return LoomPixelGrid(image)
            #endif
        }))
        return { x, y in (0 ..< 4).map { picture.pixels[y * picture.bytesPerRow + x * 4 + $0] } }
    }

    private func half(vertical: Bool = false) throws -> LoomPixelImage {
        var half = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        half.fill(CGRect(x: 0, y: 0, width: vertical ? 10 : 5, height: vertical ? 5 : 10))
        return try XCTUnwrap(half.image())
    }

    private let red = LoomColor(red: 1, green: 0, blue: 0, alpha: 1), blue = LoomColor(red: 0, green: 0, blue: 1, alpha: 1), clear: [UInt8] = [0, 0, 0, 0]

    func testAMaskInsideAnotherKeepsBoth() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        let left = try half(), lower = try half(vertical: true)
        drawing.isolated {
            $0.clip(to: $0.bounds, mask: left)
            $0.fill($0.bounds, red)
            $0.clip(to: $0.bounds, mask: lower)
            $0.fill($0.bounds, blue)
        }
        drawing.fill(CGRect(x: 8, y: 8, width: 2, height: 2), blue)
        let pixel = try pixels(drawing)
        XCTAssertEqual(drawing.steps.map(\.masks.count), [1, 2, 0])
        XCTAssertEqual([pixel(2, 2), pixel(2, 7), pixel(7, 7), pixel(9, 0)], [[0, 0, 255, 255], [255, 0, 0, 255], clear, [255, 0, 0, 255]])
    }

    func testARoundedClipOpensItsCorners() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 10))
        drawing.clip(to: drawing.bounds, cornerRadius: 40)
        drawing.fill(drawing.bounds, red)
        let pixel = try pixels(drawing)
        XCTAssertEqual([pixel(0, 0), pixel(19, 9), pixel(1, 5), pixel(10, 0)], [clear, clear, [0, 0, 255, 255], [0, 0, 255, 255]])
    }

    func testAPathClipIsReadFromTheTop() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        drawing.clip(to: drawing.bounds, path: "M0 0H4L0 4Z", box: CGSize(width: 5, height: 5))
        drawing.fill(drawing.bounds, red)
        let pixel = try pixels(drawing)
        XCTAssertEqual([pixel(0, 0), pixel(6, 0), pixel(0, 9), pixel(9, 0), pixel(5, 5)], [[0, 0, 255, 255], [0, 0, 255, 255], clear, clear, clear])
    }

    func testColorsOfAGradientHavePlaces() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 1, height: 10))
        drawing.fillGradient([red, blue], locations: [1, 0.6], from: .zero, to: CGPoint(x: 0, y: 10))
        let pixel = try pixels(drawing)
        XCTAssertEqual([pixel(0, 9), pixel(0, 4)], [[255, 0, 0, 255], [255, 0, 0, 255]])
        XCTAssertGreaterThan(pixel(0, 0)[2], 180)
        drawing.fillGradient([red, blue], locations: [1], from: .zero, to: CGPoint(x: 0, y: 10))
        guard case .gradient(_, nil, _, _) = drawing.steps[1].content else { return XCTFail() }
    }

    func testBlendsTakeAwayAndInvert() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 10, height: 10))
        drawing.fill(drawing.bounds, red)
        drawing.fill(CGRect(x: 0, y: 0, width: 5, height: 5), LoomColor(red: 0, green: 0, blue: 0, alpha: 0.6), blend: .destinationOut)
        drawing.fill(CGRect(x: 5, y: 5, width: 5, height: 5), LoomColor(red: 1, green: 1, blue: 1, alpha: 1), blend: .difference)
        let pixel = try pixels(drawing)
        XCTAssertEqual([pixel(1, 8), pixel(8, 1), pixel(1, 1), pixel(8, 8)], [[0, 0, 102, 102], [255, 255, 0, 255], [0, 0, 255, 255], [0, 0, 255, 255]])
    }

    func testAStrokedEllipseLeavesItsMiddleOpen() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 20))
        drawing.strokeEllipse(CGRect(x: 3, y: 3, width: 14, height: 14), red, width: 2)
        drawing.strokeEllipse(CGRect(x: 9, y: 9, width: 2, height: 2), blue, width: 4)
        drawing.strokeEllipse(CGRect(x: 0, y: 0, width: 5, height: 5), blue, width: 0)
        let pixel = try pixels(drawing)
        XCTAssertEqual([pixel(10, 3), pixel(3, 10), pixel(10, 5), pixel(10, 10), pixel(1, 17)], [[0, 0, 255, 255], [0, 0, 255, 255], clear, [255, 0, 0, 255], clear])
    }
}
