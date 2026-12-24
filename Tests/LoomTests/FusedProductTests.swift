import LoomSIMD
import XCTest

final class FusedProductTests: XCTestCase {
    private var state: UInt64 = 0x9e37_79b9_7f4a_7c15

    private func random() -> UInt32 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return UInt32(truncatingIfNeeded: state >> 20)
    }

    private func four(_ make: () -> Float) -> SIMD4<Float> { SIMD4(make(), make(), make(), make()) }

    private func check(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ c: SIMD4<Float>, line: UInt = #line) {
        let expected = c.addingProduct(a, b)
        for actual in [fusedProduct(a, b, adding: c), fusedProductInDouble(a, b, adding: c)] {
            for lane in 0..<4 where actual[lane].bitPattern != expected[lane].bitPattern && !(actual[lane].isNaN && expected[lane].isNaN) {
                XCTFail("\(a[lane]) * \(b[lane]) + \(c[lane]) = \(expected[lane]), not \(actual[lane])", line: line)
            }
        }
    }

    func testSpecialValues() {
        let magnitudes: [Float] = [0, .leastNonzeroMagnitude, 0x1p-140, .leastNormalMagnitude.nextDown, .leastNormalMagnitude, 0x1p-75, 0x1p-24, 0.5, 1, Float(1).nextUp, 3,
                                   0x1p63, 0x1p127, .greatestFiniteMagnitude, .infinity, .nan]
        let values = magnitudes + magnitudes.map { -$0 }
        for a in values { for b in values { for start in stride(from: 0, to: values.count, by: 4) {
            check(SIMD4(repeating: a), SIMD4(repeating: b), SIMD4(values[start], values[start + 1], values[start + 2], values[start + 3]))
        } } }
    }

    func testRandomValues() {
        for _ in 0..<20_000 {
            check(four { Float(bitPattern: random()) }, four { Float(bitPattern: random()) }, four { Float(bitPattern: random()) })
            check(four { Float(Int32(bitPattern: random())) * 0x1p-28 }, four { Float(Int32(bitPattern: random())) * 0x1p-31 }, four { Float(Int32(bitPattern: random())) * 0x1p-29 })
            check(four { Float(random() % 4096) / 256 }, four { Float(random() % 4096) / 4096 }, four { Float(random() % 4096) / 64 })
        }
    }

    func testSumsNextToTheMiddleOfTwoFloats() {
        for _ in 0..<40_000 {
            let a = four { Float(bitPattern: 0x3f80_0000 | random() >> 9) }, sign = Float(random() % 2 == 0 ? 1 : -1)
            check(a, sign * 0x1p-24 / a, four { Float(bitPattern: 0x3f80_0000 | random() >> 9) })
            check(a * 0x1p-75, sign * 0x1p-75 / a, four { Float(bitPattern: (random() >> 9) >> (random() % 23)) })
        }
    }
}
