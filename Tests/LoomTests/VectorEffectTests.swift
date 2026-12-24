import LoomGeometry
import XCTest
@testable import LoomCore

final class VectorEffectTests: XCTestCase {
    private func pixels(_ size: Int, _ color: [UInt8], _ inside: (Int, Int) -> Bool) throws -> VectorEffectPixels {
        try XCTUnwrap(VectorEffectPixels(bgra: (0..<size * size).flatMap { inside($0 % size, $0 / size) ? color : [0, 0, 0, 0] }, width: size, height: size))
    }

    private func alpha(_ p: VectorEffectPixels, _ x: Int, _ y: Int) -> Int { Int(p.bgra[(y * p.width + x) * 4 + 3]) }

    func testABlurredEdgeFollowsTheGaussian() throws {
        for deviation: Float in [0.7, 1.5, 3, 8] {
            var p = try pixels(96, [0, 0, 255, 255]) { x, _ in x < 48 }
            var effect = VectorEffect()
            effect.blur = deviation / 2
            p.apply(effect, at: CGAffineTransform(scaleX: 2, y: 2))
            for x in 24..<72 {
                let distance: Double = (Double(x) - 47.5) / (Double(deviation) * 2.0.squareRoot())
                let exact = Float(127.5 * erfc(distance))
                XCTAssertEqual(Float(alpha(p, x, 48)), exact, accuracy: 6, "\(deviation) \(x)")
                XCTAssertEqual(p.bgra[(48 * 96 + x) * 4 + 2], p.bgra[(48 * 96 + x) * 4 + 3])
            }
        }
    }

    func testShadowsLieBelowAndInside() throws {
        var effect = VectorEffect(), drop = VectorShadow(), inner = VectorShadow()
        (drop.dx, drop.dy, drop.color) = (2, 3, 0x0000_ff80)
        (inner.dx, inner.color, inner.isInner) = (1, 0x00ff_00ff, true)
        effect.shadows = [drop, inner]
        var p = try pixels(16, [0, 0, 255, 255]) { x, y in 4..<8 ~= x && 4..<8 ~= y }
        p.apply(effect, at: CGAffineTransform(scaleX: 2, y: 1))
        func at(_ x: Int, _ y: Int) -> [UInt8] { Array(p.bgra[(y * 16 + x) * 4..<(y * 16 + x) * 4 + 4]) }
        XCTAssertEqual(at(4, 4), [0, 255, 0, 255])
        XCTAssertEqual(at(7, 7), [0, 0, 255, 255])
        XCTAssertEqual(at(11, 10), [128, 0, 0, 128])
        XCTAssertEqual(at(12, 10), [0, 0, 0, 0])
        XCTAssertEqual(at(8, 6), [0, 0, 0, 0])
    }

    func testACutOutShadowIsNotSeenThroughAClearShape() throws {
        var effect = VectorEffect(), drop = VectorShadow()
        (drop.dx, drop.isCutOut, drop.isSolid) = (1, true, true)
        effect.shadows = [drop]
        var p = try pixels(8, [0, 0, 64, 64]) { x, _ in 2..<5 ~= x }
        p.apply(effect, at: .identity)
        XCTAssertEqual((0..<8).map { alpha(p, $0, 4) }, [0, 0, 64, 64, 64, 255, 0, 0])
        effect.drawsSource = false
        p = try pixels(8, [0, 0, 64, 64]) { x, _ in 2..<5 ~= x }
        p.apply(effect, at: .identity)
        XCTAssertEqual((0..<8).map { alpha(p, $0, 4) }, [0, 0, 0, 0, 0, 255, 0, 0])
    }

    func testTheBudgetCountsThePixelsOfEveryLayer() {
        var one = VectorEffect(), three = VectorEffect()
        one.blur = 1e4
        three.shadows = [VectorShadow(), VectorShadow()]
        var budget = VectorEffectBudget(left: 1000)
        XCTAssertTrue(budget.spend(three, width: 10, height: 20))
        XCTAssertEqual(budget.left, 400)
        XCTAssertFalse(budget.spend(three, width: 10, height: 20))
        XCTAssertEqual(budget.left, 400)
        XCTAssertTrue(budget.spend(one, width: 20, height: 20))
        XCTAssertFalse(budget.spend(one, width: 1, height: 1))
        var shared = VectorEffectBudget(left: 1000)
        XCTAssertFalse(shared.spend(one, width: 1, height: 1, picture: 16_000))
        XCTAssertTrue(shared.spend(one, width: 10, height: 10, picture: 8000))
        XCTAssertEqual(shared.left, 400)
        for side in [0, -1, Int.max] { XCTAssertFalse(budget.spend(one, width: side, height: side)) }
        var whole = VectorEffectBudget(), painted = 0
        while whole.spend(three, width: 1024, height: 1024) { painted += 1 }
        XCTAssertEqual(painted, 5)
        var large = VectorEffectBudget()
        XCTAssertFalse(large.spend(one, width: 2048, height: 2049))
        XCTAssertTrue(large.spend(one, width: 2048, height: 2048))
    }

    func testTheReachEndsWithTheLargestBlur() {
        var effect = VectorEffect(), shadow = VectorShadow()
        (shadow.dx, shadow.dy, shadow.blur) = (3, 4, 2)
        (effect.blur, effect.shadows) = (1, [shadow])
        XCTAssertEqual(effect.reach(at: CGAffineTransform(scaleX: 2, y: 2)), 26)
        XCTAssertEqual(effect.reach(at: CGAffineTransform(scaleX: 4, y: 0.25)), 21)
        (effect.blur, effect.shadows) = (1e4, [])
        XCTAssertEqual(effect.reach(at: CGAffineTransform(scaleX: 100, y: 100)), 768)
        XCTAssertEqual(VectorEffect.scale(of: CGAffineTransform(a: .nan, b: 0, c: 0, d: 1, tx: 0, ty: 0)), 0)
    }

    func testExtremeValuesStayInside() throws {
        var effect = VectorEffect(), shadow = VectorShadow()
        (effect.blur, shadow.blur, shadow.dx, shadow.dy) = (1e4, 1e4, 9e5, -9e5)
        effect.shadows = [shadow]
        for place in [CGAffineTransform(scaleX: 1e6, y: 1e6), CGAffineTransform(scaleX: 0, y: 0), CGAffineTransform(a: .nan, b: 0, c: 0, d: 1, tx: 0, ty: 0)] {
            var p = try pixels(12, [255, 255, 255, 255]) { _, _ in true }
            p.apply(effect, at: place)
            XCTAssertEqual(p.bgra.count, 576)
        }
        XCTAssertNil(VectorEffectPixels(bgra: [], width: 0, height: 4))
        XCTAssertNil(VectorEffectPixels(bgra: [0], width: 1, height: 1))
    }
}
