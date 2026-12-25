import XCTest
import LoomCore
import LoomCompiler
@testable import LoomUI

final class IconRasterTests: XCTestCase {
    private func vector(_ fill: String = "#000000") throws -> LoomVector {
        try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><rect x=\"1\" y=\"1\" width=\"8\" height=\"6\" fill=\"\(fill)\"/></svg>").vector
    }

    private func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return pixel[3]
    }

    func testPixelBoundsAreCheckedBeforeIntegerConversion() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        for extent in [CGFloat.infinity, CGFloat.greatestFiniteMagnitude, 2048.01] {
            XCTAssertNil(raster.bitmap(v, size: CGSize(width: extent, height: 4), scale: 2))
            XCTAssertNil(raster.bitmap(v, size: CGSize(width: 4, height: extent), scale: 2))
        }
        let edge = try XCTUnwrap(raster.bitmap(v, size: CGSize(width: 2047.75, height: 4), scale: 2))
        XCTAssertEqual(edge.image.width, 4096)
    }

    func testRasterHasBackingPixelSizeAndDrawsTheShape() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        let one = try XCTUnwrap(raster.image(v, scale: 1))
        let two = try XCTUnwrap(raster.image(v, scale: 2))
        XCTAssertEqual([one.width, one.height, two.width, two.height], [10, 8, 20, 16])
        XCTAssertEqual(alpha(one, x: 0, y: 0), 0)
        XCTAssertEqual(alpha(one, x: 5, y: 4), 255)
        XCTAssertEqual(alpha(two, x: 1, y: 1), 0)
        XCTAssertEqual(alpha(two, x: 2, y: 2), 255)
    }

    func testAnIconStandsUprightInItsPlaceInBothDirections() throws {
        let bar = try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><rect x=\"0\" y=\"0\" width=\"10\" height=\"2\" fill=\"#000000\"/></svg>").vector
        for flipped in [false, true] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 80, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            if flipped { context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 20)) }
            func rows() throws -> [Int] {
                let image = try XCTUnwrap(context.makeImage())
                return (0..<20).filter { alpha(image, x: 9, y: $0) > 0 }
            }
            for size in [CGSize(width: 0, height: 8), CGSize(width: 10, height: 0)] { LoomIconDrawing(bar).draw(in: context, rect: CGRect(origin: CGPoint(x: 4, y: 6), size: size), flipped: flipped) }
            XCTAssertEqual(try rows(), [])
            LoomIconDrawing(bar).draw(in: context, rect: CGRect(x: 4, y: 6, width: 10, height: 8), flipped: flipped)
            XCTAssertEqual(try rows(), [6, 7])
        }
    }

    func testRepeatedRequestsHitTheCacheAndReturnTheSameImage() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        let first = try XCTUnwrap(raster.bitmap(v, scale: 2))
        let again = try XCTUnwrap(raster.bitmap(v, scale: 2))
        XCTAssertTrue(first.image === again.image)
        XCTAssertEqual(raster.statistics.hits, 1)
        XCTAssertEqual(raster.statistics.misses, 1)
        _ = raster.image(v, scale: 2, tint: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        _ = raster.image(v, scale: 2, tint: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        XCTAssertEqual(raster.statistics.misses, 1)
        XCTAssertEqual(raster.statistics.count, 1)
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.makeImage()?.dataProvider?.data as Data? else { return [] }
        return [UInt8](data)
    }

    private func direct(_ v: LoomVector, scale: CGFloat, tint: CGColor? = nil) -> CGImage? {
        let w = Int((v.size.width * scale).rounded(.up)), h = Int((v.size.height * scale).rounded(.up))
        return LoomVectorRender.render(v, VectorPrepared(v.content), width: w, height: h, size: v.size, current: CGColor.loomSRGB(red: 0, green: 0, blue: 0, alpha: 1), tint: tint)
    }

    func testSingleColourIconsKeepOneAlphaMaskAndColourOnDemand() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"12\" height=\"10\" viewBox=\"0 0 12 10\"><circle cx=\"5\" cy=\"5\" r=\"3.4\" fill=\"#3366cc\"/><path d=\"M1 9 L11 1\" fill=\"none\" stroke=\"#3366cc\" stroke-opacity=\"0.5\" stroke-width=\"1.3\"/></svg>"
        let v = try LoomSVG.compile(svg).vector
        XCTAssertEqual(LoomIconRaster.solidColor(v.content), 0x3366_ccff)
        let bitmap = try XCTUnwrap(raster.bitmap(v, scale: 2))
        XCTAssertTrue(bitmap.isMask)
        XCTAssertEqual([bitmap.image.width, bitmap.image.height, bitmap.image.bitsPerPixel, bitmap.image.bytesPerRow], [24, 20, 8, 24])
        XCTAssertEqual(raster.statistics.bytes, 24 * 20)
        for scale in [CGFloat(1), 2] {
            let colored = pixels(try XCTUnwrap(raster.image(v, scale: scale)))
            let expected = pixels(try XCTUnwrap(direct(v, scale: scale)))
            XCTAssertEqual(colored.count, expected.count)
            XCTAssertLessThanOrEqual(zip(colored, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1)
        }
        let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let tinted = pixels(try XCTUnwrap(raster.image(v, scale: 2, tint: red)))
        let expected = pixels(try XCTUnwrap(direct(v, scale: 2, tint: red)))
        XCTAssertLessThanOrEqual(zip(tinted, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1)
        XCTAssertEqual(raster.statistics.count, 2)
    }

    func testMulticolourIconsKeepRGBA() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let two = try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><rect width=\"5\" height=\"8\" fill=\"#ff0000\"/><rect x=\"5\" width=\"5\" height=\"8\" fill=\"#0000ff\"/></svg>").vector
        let gradient = try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><defs><linearGradient id=\"g\"><stop offset=\"0\" stop-color=\"#000\"/><stop offset=\"1\" stop-color=\"#fff\"/></linearGradient></defs><rect width=\"10\" height=\"8\" fill=\"url(#g)\"/></svg>").vector
        for v in [two, gradient] {
            XCTAssertNil(LoomIconRaster.solidColor(v.content))
            let bitmap = try XCTUnwrap(raster.bitmap(v, scale: 2))
            XCTAssertFalse(bitmap.isMask)
            XCTAssertEqual(bitmap.image.bitsPerPixel, 32)
            XCTAssertTrue(raster.image(v, scale: 2) === bitmap.image)
            XCTAssertEqual(pixels(bitmap.image), pixels(try XCTUnwrap(direct(v, scale: 2))))
        }
    }

    func testCacheStaysWithinItsByteAndCountLimits() throws {
        let raster = LoomIconRaster(byteLimit: 4096, countLimit: 3)
        let v = try vector()
        for scale in 1...6 { _ = raster.image(v, scale: CGFloat(scale)) }
        let stats = raster.statistics
        XCTAssertLessThanOrEqual(stats.count, 3)
        XCTAssertLessThanOrEqual(stats.bytes, 4096)
        raster.removeAll()
        XCTAssertEqual(raster.statistics.count, 0)
        XCTAssertEqual(raster.statistics.bytes, 0)
    }

    func testRejectsEmptyAndHugeSizes() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        XCTAssertNil(raster.image(v, size: CGSize(width: 0, height: 4), scale: 2))
        XCTAssertNil(raster.image(v, size: CGSize(width: 5000, height: 4), scale: 1))
        XCTAssertNil(raster.image(v, scale: 0))
    }

    func testConcurrentRequestsShareOneRaster() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector("#336699")
        let lock = NSLock()
        var images: [CGImage] = []
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            guard let image = raster.bitmap(v, scale: 2)?.image else { return }
            lock.lock()
            images.append(image)
            lock.unlock()
        }
        XCTAssertEqual(images.count, 16)
        XCTAssertTrue(images.allSatisfy { $0 === images[0] })
        XCTAssertEqual(raster.statistics.misses, 1)
    }
}

final class ImageNamesHookTests: XCTestCase {
    override func tearDown() {
        LoomImageNames.named = { LoomImage(named: $0) }
        super.tearDown()
    }

    private func alpha(_ image: CGImage?, x: Int, y: Int) -> UInt8 {
        guard let image, let data = image.dataProvider?.data as Data? else { return 0 }
        return data[y * image.bytesPerRow + x * 4 + 3]
    }

    func testPlainNamesResolveThroughTheHostHook() {
        var asked: [String] = []
        LoomImageNames.named = { name in
            asked.append(name)
            guard name == "Hook_Square" else { return nil }
            return LoomImage(NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
                NSColor.black.setFill()
                rect.fill()
                return true
            })
        }
        let color = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let hooked = ImageLayer.render("Hook_Square", size: CGSize(width: 10, height: 10), color: color, scale: 2, weight: nil)
        let missing = ImageLayer.render("Hook_Missing", size: CGSize(width: 10, height: 10), color: color, scale: 2, weight: nil)
        XCTAssertEqual(asked, ["Hook_Square", "Hook_Missing"])
        XCTAssertEqual(alpha(hooked, x: 0, y: 0), 255)
        XCTAssertEqual(alpha(missing, x: 0, y: 0), 0)
        XCTAssertEqual(alpha(missing, x: 10, y: 10), 255)
    }

    func testSchemeNamesNeverReachTheHook() {
        var asked: [String] = []
        LoomImageNames.named = { asked.append($0); return nil }
        _ = ImageLayer.render("theme:Hook_Square", size: CGSize(width: 10, height: 10), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), scale: 1, weight: nil)
        _ = ImageLayer.render("../Hook_Square", size: CGSize(width: 10, height: 10), color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), scale: 1, weight: nil)
        XCTAssertEqual(asked, [])
    }
}

final class IconImageTests: XCTestCase {
    private func vector() throws -> LoomVector {
        try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"8\" viewBox=\"0 0 10 8\"><circle cx=\"5\" cy=\"4\" r=\"3.3\" fill=\"#000000\"/></svg>").vector
    }

    private func drawn(_ image: NSImage, density: CGFloat) -> [UInt8] {
        let size = image.size
        let w = Int(size.width * density), h = Int(size.height * density)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: density, y: density)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = ctx.makeImage()?.dataProvider?.data as Data? else { return [] }
        return [UInt8](data)
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.makeImage()?.dataProvider?.data as Data? else { return [] }
        return [UInt8](data)
    }

    private func cgImage(_ image: NSImage, scale: Int) -> CGImage? {
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: CGFloat(scale))])
    }

    func testVectorScaledImagesRasterOnDemandAndRedrawAboveTwice() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        let image = try XCTUnwrap(LoomIconImage.make(v, scaling: .vector, raster: raster))
        XCTAssertEqual(image.representations.count, 1)
        XCTAssertTrue(image.representations.first is LoomIconImageRep)
        XCTAssertEqual(image.rasteredScales, [])
        XCTAssertEqual(cgImage(image, scale: 2).map(pixels), raster.image(v, scale: 2).map(pixels))
        XCTAssertEqual(image.rasteredScales, [2])
        XCTAssertEqual(cgImage(image, scale: 1).map(pixels), raster.image(v, scale: 1).map(pixels))
        let held = cgImage(image, scale: 2)
        XCTAssertTrue(held === cgImage(image, scale: 2))
        XCTAssertEqual(image.rasteredScales, [1, 2])
        XCTAssertEqual(image.representations.count, 3)
        XCTAssertEqual(image.representations.compactMap { $0 as? LoomIconMaskRep }.map { $0.bitmap.image.bitsPerPixel }, [8, 8])
        let thrice = try XCTUnwrap(raster.image(v, scale: 3))
        let padded = [UInt8](try XCTUnwrap(thrice.dataProvider?.data as Data?))
        let expected = (0..<thrice.height).flatMap { row in padded[row * thrice.bytesPerRow..<row * thrice.bytesPerRow + thrice.width * 4] }
        let fresh = try XCTUnwrap(LoomIconImage.make(v, scaling: .vector, raster: raster))
        let redrawn = drawn(fresh, density: 3)
        XCTAssertEqual(redrawn.count, expected.count)
        XCTAssertLessThanOrEqual(zip(redrawn, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 2)
        XCTAssertEqual((fresh as? LoomIconImage)?.rasteredScales, [2])
        let copy = try XCTUnwrap(image.copy() as? LoomIconImage)
        XCTAssertEqual(copy.rasteredScales, [1, 2])
        XCTAssertEqual(drawn(copy, density: 3), drawn(image, density: 3))
    }

    func testDrawingRastersOnlyTheScaleItNeeds() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        let retina = try XCTUnwrap(LoomIconImage.make(v, scaling: .vector, raster: raster))
        _ = drawn(retina, density: 2)
        XCTAssertEqual(retina.rasteredScales, [2])
        let half = try XCTUnwrap(LoomIconImage.make(v, scaling: .vector, raster: raster))
        _ = drawn(half, density: 1.5)
        XCTAssertEqual(half.rasteredScales, [2])
        let plain = try XCTUnwrap(LoomIconImage.make(v, scaling: .vector, raster: raster))
        _ = drawn(plain, density: 1)
        XCTAssertEqual(plain.rasteredScales, [1])
    }

    func testImagesAskedWithoutHintsChooseLikeAnImageHoldingBothRasters() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        for scaling in [LoomVectorTable.Scaling.vector, .raster] {
            let image = try XCTUnwrap(LoomIconImage.make(v, scaling: scaling, raster: raster))
            let eager = NSImage(size: v.size)
            if scaling == .vector { eager.addRepresentation(LoomIconImageRep(LoomIconDrawing(v))) }
            for scale in [1, 2] {
                let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(raster.image(v, scale: CGFloat(scale))))
                rep.size = v.size
                eager.addRepresentation(rep)
            }
            var a = CGRect(origin: .zero, size: v.size), b = a
            let chosen = try XCTUnwrap(image.cgImage(forProposedRect: &a, context: nil, hints: nil))
            let expected = try XCTUnwrap(eager.cgImage(forProposedRect: &b, context: nil, hints: nil))
            XCTAssertEqual(image.rasteredScales, [1, 2])
            XCTAssertEqual(chosen.width, expected.width)
            XCTAssertEqual(a, b)
        }
    }

    func testColouredRastersLiveOnlyWhileACallerHoldsThem() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let v = try vector()
        let image = try XCTUnwrap(LoomIconImage.make(v, scaling: .raster, raster: raster))
        autoreleasepool {
            _ = cgImage(image, scale: 2)
            _ = drawn(image, density: 1.5)
            _ = drawn(image, density: 2)
        }
        let masks = image.representations.compactMap { $0 as? LoomIconMaskRep }
        XCTAssertEqual(masks.count, 1)
        XCTAssertFalse(masks.contains { $0.holdsColored })
        XCTAssertEqual(raster.statistics.bytes, 20 * 16)
    }

    func testRasterScaledImagesResampleTheirLargestRaster() throws {
        let raster = LoomIconRaster(byteLimit: 1 << 20, countLimit: 16)
        let image = try XCTUnwrap(LoomIconImage.make(try vector(), scaling: .raster, raster: raster))
        XCTAssertEqual(image.representations.count, 0)
        _ = drawn(image, density: 3)
        XCTAssertEqual(image.rasteredScales, [2])
        XCTAssertFalse(image.representations.contains { $0 is LoomIconImageRep })
    }
}
