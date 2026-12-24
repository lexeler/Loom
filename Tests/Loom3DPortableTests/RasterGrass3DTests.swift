@testable import Loom3D
import LoomSIMD
import XCTest

final class RasterGrass3DTests: XCTestCase {
    private let width = 200, height = 120
    private let letters = Array("/|,_#x".utf8)
    private var state: UInt32 = 1

    private func number(_ low: Float, _ high: Float) -> Float {
        state = state &* 1_664_525 &+ 1_013_904_223
        return low + (high - low) * Float(state >> 8) / Float(1 << 24)
    }

    private func isInk(_ letter: UInt8, _ u: Float, _ v: Float) -> Bool {
        switch letter {
        case UInt8(ascii: "/"): return abs(u - 0.85 + v * 0.75) < 0.05 && v > 0.14 && v < 0.84
        case UInt8(ascii: "|"): return abs(u - 0.5) < 0.06 && v > 0.1 && v < 0.92
        case UInt8(ascii: ","): return abs(u - 0.5) < 0.06 && v > 0.66 && v < 0.86
        case UInt8(ascii: "_"): return v > 0.97 || u < 0.03 && v < 0.02
        case UInt8(ascii: "#"): return (u * 3).truncatingRemainder(dividingBy: 1) < 0.2 || (v * 4).truncatingRemainder(dividingBy: 1) < 0.2
        default: return true
        }
    }

    private func mask(_ text: String, _ width: Int, _ height: Int, _: Bool) -> [UInt8]? {
        guard let letter = text.utf8.first else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width where isInk(letter, (Float(x) + 0.5) / Float(width), (Float(y) + 0.5) / Float(height)) { pixels[y * width + x] = 255 }
        }
        return pixels
    }

    private func isDrawn(_ blade: GrassBlade3D, _ x: Int, _ y: Int) -> Bool {
        let at = blade.base + blade.dy * Float(y) + blade.dx * Float(x), center = at + (blade.dx + blade.dy) * 0.5
        guard blade.glyph.covers(SIMD2(center.x, center.y) / center.z, filter: blade.filter) else { return false }
        for i in 0..<4 {
            let sample = at + blade.dx * RasterLane3D.samplesX[i] + blade.dy * RasterLane3D.samplesY[i]
            if sample.x >= 0, sample.x < sample.z, sample.y >= 0, sample.y < sample.z { return true }
        }
        return false
    }

    private func rows(_ blade: GrassBlade3D, _ start: Int) -> GrassRows3D {
        GrassRows3D(blade.left..<blade.right, base: blade.base, dx: blade.dx, dy: blade.dy, spans: start, SIMD2(Float(width), Float(height)))
    }

    func testRowsHoldEveryPixelOfABlade() throws {
        let stage = try SceneStage(nodes: "Mesh(.box)"), node = try XCTUnwrap(stage.scene.nodes.first)
        let half = SIMD2(Float(width), Float(height)) / 2
        let glyphs = try letters.map { letter in
            try XCTUnwrap(RasterGlyph3D(mask(String(UnicodeScalar(letter)), RasterGlyph3D.width, RasterGlyph3D.height, false)))
        }
        let around = M3D.perspective(fovY: 1.2, aspect: half.x / half.y, near: 0.05, far: 100) * M3D.lookAt(eye: F3(0, 0.5, 0), target: F3(1, 0.4, -4))
        let above = M3D.ortho(halfWidth: 5, halfHeight: 3, near: 0.05, far: 100) * M3D.lookAt(eye: F3(3, 9, 3), target: .zero)
        var spans = GrassSpans3D(), drawn = [0, 0], across = 0, visited = 0, boxes = 0, missing = 0
        for i in 0..<1200 {
            let letter = i % letters.count, isAbove = i % 7 == 0, reach: Float = i % 5 == 0 ? 0.6 : 6
            let size = [0.05, 0.6, 1.5, 4][i / 6 % 4] as Float
            let root = F3(number(-reach, reach), number(-0.2, 0.2), number(-reach, reach)), turn = number(-3.2, 3.2)
            let side = F3(cos(turn), 0, sin(turn)) * size * 0.625, down = F3(number(-0.6, 0.6), number(-1.1, 0.2), number(-0.6, 0.6)) * size
            guard let blade = GrassBlade3D(origin: root - down, across: side, down: down, tint: F4(repeating: 1), node: node, asciiSet: 0,
                                           glyph: glyphs[letter], projection: isAbove ? above : around, half: half) else { continue }
            let start = spans.start(letter, blade.glyph, level: blade.filter.level), rows = self.rows(blade, start)
            if blade.right - blade.left == width, blade.bottom - blade.top == height { across += 1 }
            for y in blade.top..<blade.bottom {
                let columns = rows.columns(y, spans), box = blade.left..<blade.right
                XCTAssertTrue(columns.isEmpty || box.contains(columns.lowerBound) && columns.upperBound <= box.upperBound, "blade \(i)")
                (visited, boxes) = (visited + columns.count, boxes + box.count)
                for x in box where isDrawn(blade, x, y) {
                    drawn[isAbove ? 1 : 0] += 1
                    if !columns.contains(x) { missing += 1 }
                }
            }
        }
        XCTAssertEqual(missing, 0)
        XCTAssertGreaterThan(drawn[0], 10_000)
        XCTAssertGreaterThan(drawn[1], 5000)
        XCTAssertGreaterThan(across, 20)
        XCTAssertLessThan(visited * 4, boxes)
    }

    func testRowsOfACardOnItsSideStayInsideItsBox() throws {
        let stage = try SceneStage(nodes: "Mesh(.box)"), node = try XCTUnwrap(stage.scene.nodes.first)
        let half = SIMD2(Float(width), Float(height)) / 2
        let glyph = try XCTUnwrap(RasterGlyph3D(mask("|", RasterGlyph3D.width, RasterGlyph3D.height, false)))
        let projection = M4(diagonal: F4(1 / half.x, 1 / half.y, 0.001, 1))
        for tilt in [0, 1e-16, -1e-16, 1e-20, -1e-20, 1e-38, -1e-38, 1, 1e20, -1e20, .infinity, .nan] as [Float] {
            guard let blade = GrassBlade3D(origin: F3(40, 30, 0), across: F3(0, -50, 0), down: F3(-80, 80 * tilt, 0), tint: F4(repeating: 1), node: node,
                                           asciiSet: 0, glyph: glyph, projection: projection, half: half) else {
                XCTAssertFalse(tilt.isFinite)
                continue
            }
            var spans = GrassSpans3D(), drawn = 0
            let rows = self.rows(blade, spans.start(0, glyph, level: blade.filter.level))
            for y in blade.top..<blade.bottom {
                let columns = rows.columns(y, spans)
                XCTAssertTrue(columns.isEmpty || columns.lowerBound >= blade.left && columns.upperBound <= blade.right, "row \(y), tilt \(tilt)")
                for x in blade.left..<blade.right where isDrawn(blade, x, y) {
                    drawn += 1
                    XCTAssertTrue(columns.contains(x), "\(x), \(y), tilt \(tilt)")
                }
            }
            if abs(tilt) <= 1 { XCTAssertGreaterThan(drawn, 100) }
        }
    }

    func testRowsOfTheLargestNumbersStayInsideTheirBox() throws {
        let glyph = try XCTUnwrap(RasterGlyph3D(mask("|", RasterGlyph3D.width, RasterGlyph3D.height, false)))
        var spans = GrassSpans3D()
        let start = spans.start(0, glyph, level: 0), largest = Float.greatestFiniteMagnitude / Float(width) * 0.9999
        for size in [largest, largest / 2, 1e-30] {
            for edge in stride(from: Float(width) - 2, to: Float(width) + 4, by: 0.1) {
                let rows = GrassRows3D(0..<width, base: F4(-edge * 0.4, 0, 0, 0) * size, dx: F4(0.4, 1, 1, 0) * size, dy: .zero, spans: start,
                                       SIMD2(Float(width), Float(height)))
                let columns = rows.columns(0, spans)
                XCTAssertTrue(columns.isEmpty || columns.lowerBound >= 0 && columns.upperBound <= width, "size \(size), edge \(edge)")
            }
        }
    }

    func testCuttingTheRowsOfBladesKeepsThePicture() throws {
        let field = #"GlyphGrass(area: [8, 8], density: 14, height: 0.7, sway: 2, glyphs: "/|,_#x", push: ["ball"], pushRadius: 2)"#
        let stage = try SceneStage(nodes: field + "\nMesh(.sphere).position([1, 0.2, 1]).id(\"ball\")")
        stage.step(0.3)
        let node = try XCTUnwrap(stage.scene.nodes.first { $0.grass != nil }), grass = try XCTUnwrap(node.grass)
        for (eye, target) in [(F3(0.2, 0.3, 0.1), F3(1, 0.3, -3)), (F3(0, 2, 6), F3.zero), (F3(0.5, 7, 0.4), F3.zero)] {
            for ascii in [false, true] {
                var view = SceneView3D()
                view.eye = eye
                view.viewProj = M3D.perspective(fovY: 1, aspect: Float(width) / Float(height), near: 0.05, far: 100) * M3D.lookAt(eye: eye, target: target)
                view.ascii = ascii
                var depths: [[F4]] = [], pictures: [[SIMD4<UInt8>]] = [], cut: [Int] = []
                for narrow in [6, Int.max] {
                    var frame = RasterFrame3D()
                    frame.begin(view, width: width, height: height)
                    let raster = RasterGrass3D()
                    raster.narrow = narrow
                    raster.prepare([(node, grass)], stage.scene, view, &frame, mask: mask)
                    cut.append(raster.cutBlades)
                    var depth: [F4] = [], picture: [SIMD4<UInt8>] = []
                    for top in stride(from: 0, to: height, by: RasterLane3D.bandHeight) {
                        let bottom = min(height, top + RasterLane3D.bandHeight), count = (bottom - top) * width
                        if ascii {
                            var buffer = AsciiBuffer3D(), pixels = [UInt8](repeating: 0, count: count * 4)
                            buffer.resize(area: count, bands: 1)
                            raster.drawAscii(frame, top: top, bottom: bottom, start: 0, buffer: &buffer, pixels: &pixels)
                            depth += buffer.depth.map { F4(repeating: $0) }
                            picture += buffer.info
                            for i in 0..<count { picture.append(SIMD4(pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2], pixels[i * 4 + 3])) }
                        } else {
                            var samples = [SIMD4<UInt32>](repeating: .zero, count: count), part = [F4](repeating: F4(repeating: 1), count: count)
                            raster.draw(frame, top: top, bottom: bottom, depth: &part, samples: &samples)
                            depth += part
                            picture += samples.flatMap { [$0.x, $0.y, $0.z, $0.w].map(RasterLane3D.unpacked) }
                        }
                    }
                    depths.append(depth)
                    pictures.append(picture)
                }
                XCTAssertGreaterThan(cut[0], 20)
                XCTAssertEqual(cut[1], 0)
                XCTAssertGreaterThan(depths[1].filter { $0 != F4(repeating: 1) }.count, 1000)
                XCTAssertTrue(depths[0] == depths[1], "depth from \(eye), ascii \(ascii)")
                XCTAssertTrue(pictures[0] == pictures[1], "picture from \(eye), ascii \(ascii)")
            }
        }
    }
}
