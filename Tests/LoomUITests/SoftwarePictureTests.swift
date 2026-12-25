import LoomCore
@testable import LoomUI
import XCTest

final class SoftwarePictureTests: XCTestCase {
    private let red = CGColor(srgbRed: 0.9, green: 0.1, blue: 0.2, alpha: 1)
    private let blue = CGColor(srgbRed: 0.1, green: 0.3, blue: 0.8, alpha: 0.6)
    private let green = CGColor(srgbRed: 0.2, green: 0.8, blue: 0.4, alpha: 1)

    private func grid(_ image: CGImage) -> LoomPixelGrid? {
        guard let data = image.dataProvider?.data as Data? else { return nil }
        return LoomPixelGrid(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: [UInt8](data))
    }

    private func drawing(_ width: CGFloat = 24, _ height: CGFloat = 18, scale: CGFloat = 2, isOpaque: Bool = false) -> LoomPictureDrawing {
        LoomPictureDrawing(size: CGSize(width: width, height: height), scale: scale, space: LoomRasterSpace.sRGB, isOpaque: isOpaque)
    }

    private func dot(_ side: CGFloat = 12, scale: CGFloat = 2) throws -> CGImage {
        var dot = drawing(side, side, scale: scale)
        dot.fillEllipse(CGRect(x: 1, y: 2, width: side - 2, height: side - 4), blue)
        dot.fill(CGRect(x: 0, y: 0, width: side / 2, height: 3), red)
        return try XCTUnwrap(dot.image())
    }

    private func compare(_ drawing: LoomPictureDrawing, worst limit: Int, mean: Double, note: String = "", line: UInt = #line) throws {
        let expected = try XCTUnwrap(drawing.image().flatMap(grid)), actual = try XCTUnwrap(LoomSoftwarePicture(drawing, grid: grid))
        XCTAssertEqual([actual.width, actual.height], [expected.width, expected.height], line: line)
        var worst = 0, sum = 0
        for y in 0 ..< actual.height {
            for x in 0 ..< actual.width {
                for channel in 0 ..< (drawing.isOpaque ? 3 : 4) {
                    let difference = abs(Int(actual.pixels[y * actual.bytesPerRow + x * 4 + channel]) - Int(expected.pixels[y * expected.bytesPerRow + x * 4 + channel]))
                    worst = max(worst, difference)
                    sum += difference
                }
            }
        }
        XCTAssertLessThanOrEqual(worst, limit, "worst \(note)", line: line)
        XCTAssertLessThanOrEqual(Double(sum) / Double(actual.width * actual.height * 4), mean, "mean \(note)", line: line)
    }

    func testFillsAndClears() throws {
        var drawing = drawing()
        drawing.fill(drawing.bounds, red)
        drawing.fill(CGRect(x: 3.25, y: 2, width: 9.5, height: 7), blue)
        drawing.fill(CGRect(x: 14, y: 3, width: 6, height: 6), blue, blend: .copy)
        drawing.clear(CGRect(x: 1, y: 11, width: 5, height: 5))
        try compare(drawing, worst: 2, mean: 0.5)
    }

    func testEllipses() throws {
        var drawing = drawing()
        drawing.fillEllipse(CGRect(x: 1, y: 1, width: 16, height: 16), red)
        drawing.fillEllipse(CGRect(x: 9.5, y: 4, width: 13, height: 7), blue)
        try compare(drawing, worst: 10, mean: 0.5)
    }

    func testPicturesAtTheirOwnSizeMirroredAndScaled() throws {
        var drawing = drawing()
        drawing.fill(drawing.bounds, green)
        drawing.draw(try dot(), in: CGRect(x: 1, y: 2, width: 12, height: 12))
        drawing.mirror(vertically: true)
        drawing.draw(try dot(), in: CGRect(x: 12, y: 1, width: 12, height: 12), opacity: 0.5)
        try compare(drawing, worst: 3, mean: 0.5)
        var scaled = self.drawing()
        scaled.draw(try dot(48), in: CGRect(x: 2, y: 2, width: 14, height: 14), quality: .high)
        try compare(scaled, worst: 12, mean: 1)
    }

    func testACopiedPictureReplacesWhatItCovers() throws {
        for isOpaque in [false, true] {
            var drawing = drawing(isOpaque: isOpaque)
            drawing.fill(drawing.bounds, green)
            drawing.draw(try dot(), in: CGRect(x: 1, y: 2, width: 12, height: 12), blend: .copy)
            drawing.draw(try dot(), in: CGRect(x: 13.25, y: 2, width: 8, height: 14), quality: .medium, blend: .copy)
            try compare(drawing, worst: 3, mean: 0.5, note: isOpaque ? "opaque" : "clear")
        }
    }

    private func stripes(_ width: Int, _ height: Int) throws -> CGImage {
        var drawing = drawing(CGFloat(width), CGFloat(height), scale: 1)
        for index in 0 ..< 20 {
            let stripe = CGRect(x: CGFloat(index * width) / 20, y: 0, width: CGFloat(width) / 40, height: CGFloat(height))
            drawing.fill(stripe, index % 3 == 0 ? blue : red)
        }
        drawing.fill(CGRect(x: 0, y: CGFloat(height / 3), width: CGFloat(width), height: CGFloat(height / 4)), green)
        return try XCTUnwrap(drawing.image())
    }

    func testScaledPicturesMatchCoreGraphicsAtEveryQuality() throws {
        for (width, height) in [(8, 6), (40, 30), (100, 75), (160, 120), (1000, 750)] {
            let source = try stripes(width, height)
            for (quality, limit) in [(LoomPictureDrawing.Quality.automatic, 24), (.low, 2), (.medium, 2), (.high, 24)] {
                var drawing = drawing()
                drawing.draw(source, in: drawing.bounds, quality: quality)
                try compare(drawing, worst: limit, mean: 1, note: "\(width)x\(height) \(quality)")
            }
        }
    }

    func testScaledPicturesArePlacedLikeCoreGraphics() throws {
        for (width, height) in [(8, 6), (160, 120)] {
            let source = try stripes(width, height)
            for (note, rect) in [("cropped", CGRect(x: -10, y: -4.5, width: 45, height: 33.75)), ("between pixels", CGRect(x: 1.65, y: 1.3, width: 18.75, height: 14.1)),
                                 ("narrow", CGRect(x: 0, y: 0, width: 10, height: 18))] {
                for mirrored in [false, true] {
                    var drawing = drawing()
                    if mirrored { drawing.mirror(horizontally: true, vertically: true) }
                    drawing.draw(source, in: rect, quality: .medium)
                    try compare(drawing, worst: 3, mean: 0.5, note: "\(width) \(note) \(mirrored)")
                }
            }
        }
    }

    func testTurnedPicturesMatchCoreGraphics() throws {
        var drawing = drawing()
        drawing.transform = CGAffineTransform(rotationAngle: 0.4)
        drawing.draw(try stripes(160, 120), in: drawing.bounds, quality: .medium)
        try compare(drawing, worst: 40, mean: 1)
    }

    func testAReducedPictureUsesAllOfItsPixels() {
        for width in [8193, 2_000_000] {
            let white = [UInt8](repeating: 255, count: width * 4), black = [UInt8](repeating: 0, count: width * 4)
            let all = LoomPixelTaps(at: Double(width) / 2, step: Double(width), count: width, quality: .medium)
            let half = LoomPixelTaps(at: 1, step: 2, count: 2, quality: .medium)
            let plain = LoomPixelGrid(width: width, height: 1, bytesPerRow: width * 4, pixels: white)
            XCTAssertEqual(plain.resampled(columns: [all], rows: [LoomPixelTaps(at: 0.5, step: 1, count: 1, quality: .medium)]).pixels, [255, 255, 255, 255])
            let mixed = LoomPixelGrid(width: width, height: 2, bytesPerRow: width * 4, pixels: white + black).resampled(columns: [all], rows: [half]).pixels
            XCTAssertTrue(mixed.allSatisfy { (127 ... 128).contains($0) })
        }
    }

    func testTapsStayInsideThePictureAndAddUpToOne() {
        for quality in [LoomPictureDrawing.Quality.automatic, .low, .medium, .high] {
            for count in [1, 2, 7] {
                for step in [0.1, 1, 1.5, 40] {
                    for center in [-5, 0, 0.3, 1, 3.5, 7, 90] {
                        let taps = LoomPixelTaps(at: center, step: step, count: count, quality: quality)
                        XCTAssertGreaterThanOrEqual(taps.first, 0)
                        XCTAssertLessThanOrEqual(taps.first + taps.weights.count, count)
                        XCTAssertEqual(taps.weights.reduce(0, +), 1, accuracy: 1e-9, "\(quality) \(count) \(step) \(center)")
                    }
                }
            }
        }
    }

    func testASlantedPictureDoesNotSkipRows() throws {
        var rows = drawing(64, 64, scale: 1)
        for y in 0 ..< 32 { rows.fill(CGRect(x: 0, y: CGFloat(y * 2), width: 64, height: 1), red) }
        let source = try XCTUnwrap(rows.image())
        var drawing = drawing(64, 8, scale: 1)
        drawing.transform = CGAffineTransform(a: 1, b: 0, c: 1, d: 0.125, tx: -30, ty: 0)
        drawing.draw(source, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let picture = try XCTUnwrap(LoomSoftwarePicture(drawing, grid: grid))
        XCTAssertEqual(Double(picture.pixels[4 * picture.bytesPerRow + 20 * 4 + 3]), 128, accuracy: 12)
    }

    func testAPictureOutsideTheDrawingIsNotRead() throws {
        let source = try stripes(160, 120)
        var drawing = drawing(), reads = 0
        drawing.draw(source, in: CGRect(x: 500, y: 500, width: 20, height: 20))
        drawing.clip(to: CGRect(x: -90, y: -90, width: 20, height: 20), mask: source)
        drawing.fill(drawing.bounds, red)
        let picture = LoomSoftwarePicture(drawing) { _ in
            reads += 1
            return nil
        }
        XCTAssertEqual(picture?.pixels.max(), 0)
        XCTAssertEqual(reads, 0)
    }

    func testMasksAndBlends() throws {
        for blend in [LoomPictureDrawing.Blend.normal, .copy, .softLight, .sourceIn, .destinationIn, .destinationOut, .difference] {
            var drawing = drawing()
            drawing.fill(drawing.bounds, green)
            drawing.draw(try dot(), in: CGRect(x: 6, y: 3, width: 12, height: 12), blend: blend)
            try compare(drawing, worst: 3, mean: 0.6, note: "\(blend)")
        }
        var drawing = drawing()
        drawing.fill(drawing.bounds, green)
        drawing.mirror(horizontally: true)
        drawing.clip(to: CGRect(x: 1, y: 2, width: 12, height: 12), mask: try dot())
        drawing.fill(drawing.bounds, red)
        try compare(drawing, worst: 3, mean: 0.5)
        drawing.clip(to: CGRect(x: 4, y: 5, width: 12, height: 12), mask: try dot())
        drawing.fill(drawing.bounds, blue, blend: .difference)
        drawing.clear(CGRect(x: 6, y: 6, width: 4, height: 9))
        try compare(drawing, worst: 3, mean: 0.5, note: "nested")
        drawing.fillGradient([red, blue], from: .zero, to: CGPoint(x: 0, y: 18))
        try compare(drawing, worst: 4, mean: 0.5, note: "nested gradient")
    }

    func testStrokedEllipses() throws {
        for (rect, width) in [(CGRect(x: 2, y: 2, width: 14, height: 14), 2), (CGRect(x: 2, y: 2, width: 14, height: 14), 1), (CGRect(x: 1.5, y: 3, width: 21, height: 11), 1), (CGRect(x: 8, y: 6, width: 7, height: 7), 5)] as [(CGRect, CGFloat)] {
            var drawing = drawing()
            drawing.strokeEllipse(rect, red, width: width)
            try compare(drawing, worst: 22, mean: 0.6, note: "\(rect) \(width)")
        }
    }

    func testRoundedClips() throws {
        for (rect, radius) in [(CGRect(x: 1, y: 1, width: 16, height: 16), 8), (CGRect(x: 2, y: 3, width: 20, height: 12), 4), (CGRect(x: 2, y: 3, width: 20, height: 12), 0)] as [(CGRect, CGFloat)] {
            var drawing = drawing()
            drawing.clip(to: rect, cornerRadius: radius)
            drawing.fillGradient([red, green], from: .zero, to: CGPoint(x: 0, y: 18))
            drawing.clip(to: CGRect(x: 4, y: 2, width: 12, height: 12), mask: try dot())
            drawing.fill(drawing.bounds, blue)
            try compare(drawing, worst: 14, mean: 0.8, note: "\(rect) \(radius)")
        }
    }

    func testClipsWithAPath() throws {
        let ring = "M0 0H10V10H0ZM3 3V7H7V3Z", drop = "M5 0C9 4 10 5 10 7 10 9 8 10 5 10Q0 10 0 7C0 5 1 4 5 0"
        for (data, mirrored) in [(ring, false), (drop, false), (drop, true)] {
            for scale: CGFloat in [1, 2] {
                var drawing = drawing(scale: scale)
                if mirrored { drawing.mirror(vertically: true) }
                drawing.clip(to: CGRect(x: 2, y: 1, width: 18, height: 15), path: data, box: CGSize(width: 10, height: 10))
                drawing.fill(drawing.bounds, blue)
                try compare(drawing, worst: 24, mean: 0.8, note: "\(data) \(mirrored) \(scale)")
            }
        }
    }

    func testGradientsWithPlacesForTheirColors() throws {
        for (colors, places) in [([red, green], [0.2, 1]), ([green, red], [1, 0.2]), ([red, blue, green], [0, 0.7, 0.9])] as [([LoomColor], [CGFloat])] {
            var drawing = drawing()
            drawing.fillGradient(colors, locations: places, from: .zero, to: CGPoint(x: 0, y: 18))
            try compare(drawing, worst: places.count > 2 ? 10 : 3, mean: 1.2, note: "\(places)")
        }
    }

    func testALineIsDrawnInTheMiddleByItsInk() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 40, height: 40), scale: 2)
        drawing.fill(drawing.bounds, blue)
        drawing.drawCentered(LoomCoreTextBackend.Label("H", font: .systemFont(ofSize: 20), color: red), in: drawing.bounds)
        let picture = try XCTUnwrap(drawing.image().flatMap(grid))
        let inked: (Int, Int) -> Bool = { picture.bytes($0, $1).z > 200 }
        let columns = (0 ..< 80).filter { x in (0 ..< 80).contains { inked(x, $0) } }, rows = (0 ..< 80).filter { y in (0 ..< 80).contains { inked($0, y) } }
        XCTAssertEqual(Double(try XCTUnwrap(columns.first) + XCTUnwrap(columns.last)) / 2, 39.5, accuracy: 1.5)
        XCTAssertEqual(Double(try XCTUnwrap(rows.first) + XCTUnwrap(rows.last)) / 2, 39.5, accuracy: 1.5)
        try compare(drawing, worst: 40, mean: 1)
    }

    func testAShadedAreaKeepsItsMaskOnEveryRow() throws {
        var picture = try XCTUnwrap(LoomSoftwarePicture(drawing(4, 6, scale: 1), grid: grid))
        let clip = LoomSoftwarePicture.Clip(columns: 0 ..< 4, rows: 0 ..< 6, mask: [Float](repeating: 0.5, count: 24), isCrisp: false)
        picture.paint(.gradient([green, green], locations: nil, from: .zero, to: CGPoint(x: 0, y: 6)), blend: .normal, transform: .identity, clip: clip, grid: grid)
        XCTAssertEqual((0 ..< 6).map { picture.pixels[$0 * picture.bytesPerRow + 3] }, [128, 128, 128, 128, 128, 128])
    }

    func testGradientsAndOpaquePictures() throws {
        for degrees in [0, 45, 90, 200] as [CGFloat] {
            var drawing = drawing(isOpaque: true)
            drawing.fillGradient([red, green, blue.copy(alpha: 1)!], in: drawing.bounds, degrees: degrees)
            drawing.fill(CGRect(x: 2, y: 2, width: 5, height: 5), blue)
            try compare(drawing, worst: 6, mean: 1)
        }
    }

    func testAPictureWithoutPixelsIsRefused() {
        XCTAssertNil(LoomSoftwarePicture(drawing(1_000_000, 1_000_000), grid: grid))
    }
}
