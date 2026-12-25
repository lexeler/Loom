import Foundation
@testable import Loom3D
import LoomSIMD
import XCTest

final class AsciiReferenceTests: XCTestCase {
    private struct Generator {
        var state: UInt64

        mutating func below(_ count: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(count))
        }

        mutating func unit() -> Float { Float(below(4096)) / 4095 }
        mutating func byte() -> UInt8 { UInt8(below(256)) }
    }

    private func frame(_ random: inout Generator, cols: Int, rows: Int, width: Int, height: Int) -> AsciiInput3D {
        var input = AsciiInput3D(width: width, height: height, cols: cols, rows: rows, pixels: [], depth: [], info: [], config: Ascii3DConfig())
        let isSmooth = random.below(3) == 0
        for y in 0..<height {
            for x in 0..<width {
                let block = (x / 5 + y / 3) % 3, isNoise = random.below(4) == 0
                input.depth.append(isNoise ? random.unit() : isSmooth ? 0.5 + Float(x) * 0.001 : [0.2, 0.6, 1][block])
                input.info.append(SIMD4(random.byte(), isNoise ? UInt8(random.below(8)) : UInt8(block), UInt8(random.below(3)), isNoise ? random.byte() : UInt8(block * 90)))
                input.pixels += isNoise ? [random.byte(), random.byte(), random.byte(), 255] : [UInt8(block * 100), 80, UInt8(block * 60), 255]
            }
        }
        input.sets = [AsciiNodeSets.defaults, F4(0.7, 0.4, 1, 1), F4(1.6, 0, 0, 1)]
        input.tints = [.zero, F4(0.6, 0.1, -0.1, 0.7), .zero]
        return input
    }

    private func edges(_ input: AsciiInput3D) -> [UInt8] {
        let width = input.width, height = input.height
        func at(_ x: Int, _ y: Int) -> Int { min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1) }
        func luma(_ x: Int, _ y: Int) -> Float {
            let i = at(x, y) * 4
            return Float(input.pixels[i]) / 255 * 0.2126 + Float(input.pixels[i + 1]) / 255 * 0.7152 + Float(input.pixels[i + 2]) / 255 * 0.0722
        }
        func narrow(_ x: Int, _ y: Int) -> Float { (luma(x - 1, y) + 2 * luma(x, y) + luma(x + 1, y)) / 4 }
        func wide(_ x: Int, _ y: Int) -> Float { (luma(x - 2, y) + 4 * luma(x - 1, y) + 6 * luma(x, y) + 4 * luma(x + 1, y) + luma(x + 2, y)) / 16 }
        func detail(_ i: Int) -> Float {
            let x = i % width, y = i / width
            let fine = (narrow(x, y - 1) + 2 * narrow(x, y) + narrow(x, y + 1)) / 4
            let side = wide(x, y - 2) + 4 * wide(x, y - 1) + 4 * wide(x, y + 1) + wide(x, y + 2)
            return fine - (side + 6 * wide(x, y)) / 16 > 0.004 ? 1 : 0
        }
        func direction(_ x: Float, _ y: Float) -> UInt8 {
            let angle = atan2(y, x)
            return UInt8((angle < 0 ? angle + 3.1415927 : angle) / 0.7853982 + 0.5) & 3
        }
        func edge(_ i: Int) -> UInt8 {
            func signs(_ x: Int, _ y: Int) -> F3 {
                let p = at(i % width + x, i / width + y)
                return F3(input.depth[p], Float(input.info[p].w) / 255, detail(p))
            }
            let a = signs(-1, -1), b = signs(0, -1), c = signs(1, -1), d = signs(-1, 0), e = signs(1, 0), f = signs(-1, 1), g = signs(0, 1), h = signs(1, 1)
            let right: F3 = c + 2 * e + h, left: F3 = a + 2 * d + f, below: F3 = f + 2 * g + h, above: F3 = a + 2 * b + c
            let x = right - left, y = below - above, strength = x * x + y * y, center = input.depth[i]
            let bend = abs(4 * center - b.x - g.x - d.x - e.x), near = max(1e-6, 1 - max(center, b.x, g.x, d.x, e.x))
            if bend > 0.6 * near, strength.x > 0 { return 5 + direction(x.x, y.x) }
            if strength.y > 0.55 * 0.55, center < 1 { return 1 + direction(x.y, y.y) }
            return input.info[i].y != 1 && input.info[i].y != 2 && strength.z > 2.25 ? 1 + direction(x.z, y.z) : 0
        }
        return (0..<width * height).map(edge)
    }

    func testEdgesFollowTheirFormulaForEveryWidth() {
        var random = Generator(state: 1), found = Set<UInt8>()
        for width in 1...21 {
            for height in [1, 2, 3, 4, 7, 12] {
                let input = frame(&random, cols: 1, rows: 1, width: width, height: height), expected = edges(input)
                var search = AsciiEdges3D(input), result = [UInt8](repeating: 9, count: width % 2 == 0 ? width * height : 0)
                search.find(into: &result)
                XCTAssertEqual(result, expected, "\(width) x \(height)")
                found.formUnion(result)
            }
        }
        XCTAssertEqual(found, Set(0...8))
    }

    private func picture(_ image: AsciiImage3D, _ width: Int, _ height: Int) -> [UInt8] {
        let frame = image.frame, cw = frame.cellWidth, ch = frame.cellHeight, block = frame.fineLevel * frame.fineLevel
        func quantize(_ color: F3) -> F3 {
            guard frame.config.levels >= 2 else { return color }
            let steps = Float(frame.config.levels - 1)
            return F3((color.x * steps).rounded(), (color.y * steps).rounded(), (color.z * steps).rounded()) / steps
        }
        func mix(_ a: F3, _ b: F3, _ share: Float) -> F3 { a * (1 - share) + b * share }
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let col = x / cw, row = y / ch, index = row * frame.cols + col, cell = image.coarse[index]
            let u = Float(x) + 0.5, v = Float(y) + 0.5
            var color: F3
            if cell.mode == 1 {
                let uv = SIMD2(u, v) / SIMD2(Float(frame.cols * cw), Float(frame.rows * ch))
                let p = min(frame.height - 1, Int(uv.y * Float(frame.height))) * frame.width + min(frame.width - 1, Int(uv.x * Float(frame.width)))
                color = frame.sample(uv) * frame.sets[Int(frame.info[p].z)].x
            } else if cell.mode == 0.5, let fine = image.fine {
                let level = frame.fineLevel, w = max(1, cw / level), h = max(1, ch / level)
                let sx = min(x / w, (col + 1) * level - 1), sy = min(y / h, (row + 1) * level - 1)
                let start = image.coarse[..<index].count { $0.mode == 0.5 } * block
                let part = image.detail[start + (sy - row * level) * level + sx - col * level]
                color = mix(quantize(part.paper), quantize(part.ink), fine.coverage(part.glyph, min(x - sx * w, w - 1), min(y - sy * h, h - 1)))
            } else {
                let px = max(0, u / Float(cw) - 0.5), py = max(0, v / Float(ch) - 0.5), left = Int(px), top = Int(py)
                func paper(_ x: Int, _ y: Int) -> F3 { image.coarse[min(y, frame.rows - 1) * frame.cols + min(x, frame.cols - 1)].paper }
                let upper = mix(paper(left, top), paper(left + 1, top), px - Float(left)), lower = mix(paper(left, top + 1), paper(left + 1, top + 1), px - Float(left))
                let base = frame.config.crisp ? cell.paper : mix(upper, lower, py - Float(top))
                color = mix(quantize(base), quantize(cell.ink), image.atlas.coverage(cell.glyph, x - col * cw, y - row * ch))
            }
            if frame.config.vignette > 0 {
                let place = frame.config.crisp ? SIMD2(Float(col * cw) + Float(cw) * 0.5, Float(row * ch) + Float(ch) * 0.5) : SIMD2(u, v)
                let q = place / SIMD2(Float(width), Float(height)) * 2 - 1
                color *= 1 - frame.config.vignette * 0.225 * (q.x * q.x + q.y * q.y)
            }
            func byte(_ value: Float) -> UInt8 { UInt8(value > 0 ? (min(value, 1) * 255).rounded(.toNearestOrEven) : 0) }
            return [byte(color.x), byte(color.y), byte(color.z), 255]
        }
        return (0..<width * height).flatMap { pixel($0 % width, $0 / width) }
    }

    func testThePictureFollowsItsFormulaForEveryLook() {
        var random = Generator(state: 2), modes = Set<Float>()
        for look in 0..<48 {
            let cols = 1 + random.below(5), rows = 1 + random.below(4), cell = SIMD2(4 + random.below(9), 6 + random.below(9))
            var input = frame(&random, cols: cols, rows: rows, width: cols * 6, height: rows * 8)
            (input.cellWidth, input.cellHeight, input.fineLevel) = (cell.x, cell.y, 1 + look % 4)
            input.config.crisp = look % 2 == 0
            input.config.levels = look % 3 == 0 ? 2 + random.below(6) : 0
            input.config.vignette = look % 5 < 2 ? random.unit() : 0
            func masks(_ slot: SIMD2<Int>) -> AsciiMasks3D {
                AsciiMasks3D(slot: slot, config: input.config) { text, w, h, _ in
                    (0..<w * h).map { i in [0, 255, UInt8(truncatingIfNeeded: i * 31 + Int(text.unicodeScalars.first?.value ?? 0) * 7)][(i + text.unicodeScalars.count) % 3] }
                }
            }
            func cells(_ count: Int, _ modes: [Float]) -> [AsciiCell3D] {
                (0..<count).map { _ in
                    AsciiCell3D(ink: F3(random.unit(), random.unit(), random.unit()), paper: F3(random.unit(), random.unit(), random.unit()),
                                glyph: random.below(40), mode: modes[random.below(modes.count)])
                }
            }
            let isDivided = input.fineLevel > 1, coarse = cells(cols * rows, isDivided ? [0, 0, 0.5, 1] : [0, 0, 1])
            let fine = isDivided ? masks(SIMD2(max(2, cell.x / input.fineLevel), max(2, cell.y / input.fineLevel))) : nil
            let detail = cells(coarse.count { $0.mode == 0.5 } * input.fineLevel * input.fineLevel, [0])
            let image = AsciiImage3D(frame: input, atlas: masks(cell), coarse: coarse, fine: fine, detail: detail)
            let width = max(1, cols * cell.x - random.below(cell.x)), height = max(1, rows * cell.y - random.below(cell.y))
            var pixels: [UInt8] = []
            image.compose(width: width, height: height, pixels: &pixels)
            XCTAssertEqual(pixels, picture(image, width, height), "look \(look)")
            modes.formUnion(coarse.map(\.mode))
        }
        XCTAssertEqual(modes, [0, 0.5, 1])
    }
}
