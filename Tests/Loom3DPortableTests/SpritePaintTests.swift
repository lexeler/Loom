@testable import Loom3D
import XCTest

final class SpritePaintTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64 = 7

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ state >> 29
        }
    }

    private func byte(_ light: Float) -> UInt8 { UInt8(min(1, SceneSprite3D.encoded(light)) * 255 + 0.5) }

    private func blended(_ source: F4, _ target: SIMD4<UInt8>, additive: Bool, linear: Bool) -> SIMD4<UInt8> {
        let scale = additive ? 1 : 1 - source.w
        func channel(_ i: Int) -> UInt8 {
            guard linear, i < 3 else { return UInt8(min(255, source[i] * 255 + Float(target[i]) * scale + 0.5)) }
            return byte(source[i] + SceneLight3D.linear(Float(target[i]) / 255) * scale)
        }
        return SIMD4(channel(0), channel(1), channel(2), channel(3))
    }

    func testEveryByteStartsAtTheSameLightAsTheCurve() {
        let light = SpriteLight3D.shared
        func check(_ bits: UInt32) {
            let value = Float(bitPattern: bits), wanted = byte(value)
            let shown = light.encoded(F4(value, value, value, 0), alpha: 7)
            if shown != SIMD4(wanted, wanted, wanted, 7) { XCTFail("\(value) gives \(shown), not \(wanted)") }
        }
        for code in 1...255 {
            var low: Float = 0, high: Float = 1
            while low.nextUp < high {
                let middle = Float(bitPattern: (low.bitPattern + high.bitPattern) / 2)
                if byte(middle) < code { low = middle } else { high = middle }
            }
            for bits in high.bitPattern - 40...high.bitPattern + 40 { check(bits) }
        }
        for bits in stride(from: 0, through: Float(4).bitPattern, by: 65_521) { check(bits) }
        for value in [Float.greatestFiniteMagnitude, .infinity, .leastNonzeroMagnitude] { check(value.bitPattern) }
    }

    func testBlendGivesTheBytesOfTheFormula() {
        var random = Dice()
        for additive in [false, true] {
            for linear in [false, true] {
                let mix = SpriteBlend3D(additive: additive, linear: linear)
                for round in 0..<4_000 {
                    let alpha = round % 7 == 0 ? 1 : Float.random(in: 0...1, using: &random)
                    var source = F4(repeating: alpha), target = SIMD4<UInt8>(repeating: 255)
                    if round % 5 > 0 {
                        for i in 0..<3 { source[i] = Float.random(in: 0...1, using: &random) }
                        for i in 0..<4 { target[i] = UInt8.random(in: 0...255, using: &random) }
                    }
                    XCTAssertEqual(mix.blend(source, over: target), blended(source, target, additive: additive, linear: linear), "\(source) over \(target)")
                }
            }
        }
    }

    func testAWhitePictureShowsTheTintItself() throws {
        XCTAssertEqual(SceneLight3D.linear(1), 1)
        let white = try XCTUnwrap(SceneSprite3D(width: 1, height: 1, bgra: [128, 128, 128, 128]))
        for tint in [F4(0.25, 1, 3, 1), F4(1, 0, 1e30, 0.5), F4(-1, 0.002, 0.9, 7)] {
            let alpha = min(1, 128 / Float(255) * min(1, tint.w))
            for linear in [false, true] {
                func wanted(_ tint: Float) -> Float {
                    if !linear && tint == 1 { return alpha }
                    let light = max(0, tint)
                    return min(1, (linear ? light : SceneSprite3D.encoded(light)) * alpha)
                }
                let shown = white.sample(SIMD2(0.5, 0.5), extra: F4(0, 1, 1, 0), color: tint, linear: linear)
                XCTAssertEqual(shown, F4(wanted(tint.x), wanted(tint.y), wanted(tint.z), alpha))
            }
        }
    }
}
