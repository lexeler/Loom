@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class RadialGradientTests: XCTestCase {
    private func stacked(_ layers: ArraySlice<Ink>) -> Ink {
        layers.reduce(Ink.clear) { below, ink in
            let a = ink.a + below.a * (1 - ink.a)
            func part(_ top: Double, _ old: Double) -> Double { a > 0 ? (top * ink.a + old * below.a * (1 - ink.a)) / a : 0 }
            return Ink(part(ink.r, below.r), part(ink.g, below.g), part(ink.b, below.b), a)
        }
    }

    private func check(_ inks: [Ink], line: UInt = #line) throws {
        let layers = try XCTUnwrap(Canvas.overlays(inks), line: line)
        XCTAssertEqual(layers.count, inks.count, line: line)
        for i in inks.indices {
            let shown = stacked(layers[0...i])
            XCTAssertEqual(shown.a, inks[i].a, accuracy: 0.012, line: line)
            guard inks[i].a > 0.05 else { continue }
            for (a, b) in [(shown.r, inks[i].r), (shown.g, inks[i].g), (shown.b, inks[i].b)] { XCTAssertEqual(a, b, accuracy: 0.012 / max(0.05, inks[i].a), line: line) }
        }
    }

    private func ramp(_ from: Ink, _ to: Ink) -> [Ink] { (0...24).map { from.mixed(to, Double($0) / 24) } }

    func testOverlappingLayersAddUpToTheGradient() throws {
        let blue = Ink(0.1, 0.4, 0.9), night = Ink(0.05, 0.1, 0.2)
        try check(ramp(night, blue))
        try check(ramp(blue.opaque(0), blue))
        try check(ramp(.clear, blue))
        try check(ramp(blue.opaque(0), blue.opaque(0.3)))
        try check(ramp(blue.opaque(0.2), blue.opaque(0.2)))
        try check([.clear, .clear, blue.opaque(0.5), blue, night])
    }

    func testAGradientThatCannotBeLayeredKeepsItsRings() {
        let blue = Ink(0.1, 0.4, 0.9)
        XCTAssertNil(Canvas.overlays(ramp(blue, blue.opaque(0))))
        XCTAssertNil(Canvas.overlays(ramp(Ink(1, 0, 0, 0.5), Ink(0, 0, 1, 0.5))))
    }

    func testLargeGradientsHaveMoreStepsUpToALimit() {
        let solid = [Ink(0, 0, 0), Ink(1, 1, 1)]
        XCTAssertEqual(Canvas.ringCount(5, solid), 16)
        XCTAssertGreaterThan(Canvas.ringCount(200, solid), Canvas.ringCount(100, solid))
        XCTAssertEqual(Canvas.ringCount(4000, solid), 96)
        XCTAssertEqual(Canvas.ringCount(1e300, solid), 96)
        XCTAssertEqual(Canvas.ringCount(.infinity, solid), 96)
        XCTAssertEqual(Canvas.ringCount(4000, [Ink(0, 0, 1, 0.2), Ink(0, 0, 1, 0)]), 13)
        XCTAssertEqual(Canvas.ringCount(4000, [Ink(0, 0, 1, 0.2), .clear, Ink(0, 0, 1, 0.2)]), 51)
    }

    func testNeighbouringRingsStayCloseWhenColorAndOpacityChange() {
        func shown(_ ink: Ink) -> [Double] { [ink.a, ink.r * ink.a, ink.g * ink.a, ink.b * ink.a].map { $0 * 255 } }
        let fades: [(Ink, Ink)] = [(Ink(0, 0, 1, 0.3), .clear), (.clear, Ink(1, 0.5, 0, 0.3)), (Ink(1, 0, 0, 0.4), Ink(0, 0, 1, 0.1)), (Ink(1, 1, 1, 0.1), Ink(0, 0, 0, 0.45)), (.clear, Ink(0, 0, 0, 0.3)), (.clear, Ink(0, 1, 0, 0.3))]
        for (from, to) in fades {
            let count = Canvas.ringCount(4000, [from, to])
            XCTAssertLessThan(count, 96)
            for ring in 1...count {
                let before = shown(from.mixed(to, Double(ring - 1) / Double(count))), after = shown(from.mixed(to, Double(ring) / Double(count)))
                for (a, b) in zip(before, after) { XCTAssertEqual(a, b, accuracy: 4) }
            }
        }
    }

    func testAFadedOpaqueGradientKeepsItsSteps() throws {
        func rings(_ from: Ink, _ to: Ink, _ alpha: Double, _ radius: Double = 300) throws -> Canvas.Rings {
            try XCTUnwrap(Canvas.rings([(0, from.faded(alpha)), (1, to.faded(alpha))], radius))
        }
        let orange = Ink(1, 0.6, 0), violet = Ink(0.5, 0, 1)
        guard case let .inward(solid) = try rings(orange, violet, 1) else { return XCTFail("an opaque gradient is layered") }
        XCTAssertEqual(solid.count, 97)
        XCTAssertEqual(Canvas.ringCount(300, [orange.faded(0.99), violet.faded(0.99)]), 64)
        for (alpha, count) in [(0.99, 64), (0.5, 32)] {
            guard case let .apart(inks) = try rings(orange, violet, alpha) else { return XCTFail("\(alpha)") }
            XCTAssertEqual(inks.count, count + 1)
            XCTAssertTrue(inks.allSatisfy { abs($0.a - alpha) < 1e-9 })
        }
        guard case let .apart(few) = try rings(orange, violet, 0.1) else { return XCTFail("a faint gradient") }
        XCTAssertEqual(few.count, 25)
    }
}
