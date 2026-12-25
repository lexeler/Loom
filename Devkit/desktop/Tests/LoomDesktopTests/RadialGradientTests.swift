import CLoomHost
@testable import LoomDesktop
import LoomCore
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

    #if !os(Android)
    private struct Fade {
        var colors: [String]
        var stops: [Double] = []
        var start = (x: 0.5, y: 0.5), end = (x: 1.0, y: 1.0)
        var size = (width: 60.0, height: 60.0)
        var opacity = 1.0
        var look = ""

        var source: String {
            let names = colors.map { "\"\($0)\"" }.joined(separator: ", "), places = stops.isEmpty ? "" : ", stops: \(stops)"
            let view = "Rect().gradient(colors: [\(names)]\(places), type: \"radial\", start: [\(start.x), \(start.y)], end: [\(end.x), \(end.y)])"
            return view + ".frame(width: \(Int(size.width)), height: \(Int(size.height)))\(look).opacity(\(opacity))"
        }

        func color(_ x: Double, _ y: Double, _ palette: Palette) -> [Double] {
            let inks = colors.map { palette.ink(ColorRef(.string($0)), "clear") }
            let places = stops.isEmpty ? inks.indices.map { Double($0) / Double(inks.count - 1) } : stops
            let at = min(1, hypot((x - start.x) / (end.x - start.x), (y - start.y) / (end.y - start.y)))
            let next = places.firstIndex { $0 > at } ?? inks.count, i = min(max(0, next - 1), inks.count - 2)
            let part = max(0, min(1, (at - places[i]) / (places[i + 1] - places[i]))), from = inks[i], to = inks[i + 1]
            func mixed(_ part: Double, _ a: Double, _ b: Double) -> Double { a + (b - a) * part }
            let alpha = mixed(part, from.a, to.a) * opacity
            return [(from.r, to.r), (from.g, to.g), (from.b, to.b)].map { (mixed(part, $0, $1) * alpha + 128 / 255 * (1 - alpha)) * 255 }
        }
    }

    private func picture(_ body: String, _ size: CGSize, theme: String) throws -> TestPNG.Picture {
        let source = "ZStack { \(body) }.fillWidth().fillHeight().background(\"#808080\")"
        return try XCTUnwrap(TestPNG.decode(try PaintStage(source, size, theme: theme).shot()))
    }

    private func checkEveryPixel(_ fade: Fade, theme: String = "Day", within limit: Double = 2, rows: Int = 1, line: UInt = #line) throws {
        let room = CGSize(width: fade.size.width + 20, height: fade.size.height + 20)
        let shown = try picture(fade.source, room, theme: theme), palette = try Palette(file: nil, name: theme)
        let width = Int(fade.size.width), height = Int(fade.size.height)
        XCTAssertEqual(shown.width, width + 20, line: line)
        var furthest = 0.0, jump = 0.0
        for y in stride(from: 0, to: height, by: rows) {
            var before: (found: [Double], goal: [Double])?
            for x in 0..<width {
                let rgb = shown.rgb(x + 10, y + 10), found = [rgb.r, rgb.g, rgb.b].map(Double.init)
                let goal = fade.color((Double(x) + 0.5) / Double(width), (Double(y) + 0.5) / Double(height), palette)
                for i in 0..<3 {
                    furthest = max(furthest, abs(found[i] - goal[i]))
                    if let before { jump = max(jump, abs(found[i] - before.found[i]) - abs(goal[i] - before.goal[i])) }
                }
                before = (found, goal)
            }
        }
        XCTAssertLessThanOrEqual(furthest, limit, "\(fade.source): away from the exact color", line: line)
        XCTAssertLessThanOrEqual(jump, limit, "\(fade.source): a step between neighbours", line: line)
    }

    func testEveryPixelHasItsOwnColor() throws {
        let blue = ["#ffffff", "#1060c0"]
        try checkEveryPixel(Fade(colors: blue))
        try checkEveryPixel(Fade(colors: ["#ff0000", "#00ff00", "#0000ff"], stops: [0.1, 0.45, 0.9]))
        try checkEveryPixel(Fade(colors: ["#ffffff", "#ffffff", "#ffffff00"], stops: [0, 0.72, 1]))
        try checkEveryPixel(Fade(colors: ["#ffffff", "clear"]))
        try checkEveryPixel(Fade(colors: ["#ffb62766", "#0040ff"], opacity: 0.5), within: 2.5)
        try checkEveryPixel(Fade(colors: blue, size: (90, 40)))
        try checkEveryPixel(Fade(colors: blue, start: (0.3, 0.1), end: (0.8, 0.9), size: (80, 50)))
    }

    func testALargeGradientIsAsSmoothAsASmallOne() throws {
        let size = (width: 900.0, height: 640.0)
        try checkEveryPixel(Fade(colors: ["#ffffff", "#000000"], size: size), rows: 7)
        try checkEveryPixel(Fade(colors: ["#ffffff", "#1060c0"], start: (0.1, 0.2), end: (0.9, 1), size: size), within: 2.5, rows: 7)
        try checkEveryPixel(Fade(colors: ["#ffffff", "#ffffff", "clear"], stops: [0, 0.78, 1], size: size), within: 4, rows: 7)
    }

    func testTheColorsOfAThemeAreMixedByPixelDayAndNight() throws {
        for theme in ["Day", "Night"] {
            try checkEveryPixel(Fade(colors: ["accent", "background"]), theme: theme)
            try checkEveryPixel(Fade(colors: ["text@0.8", "text@0"]), theme: theme)
        }
    }

    func testATurnedCircleKeepsItsColors() throws {
        let fade = "Rect().gradient(colors: [\"#ffffff\", \"#1060c0\"], type: \"radial\").frame(width: 60, height: 60)", size = CGSize(width: 100, height: 100)
        let straight = try picture(fade, size, theme: "Day"), turned = try picture(fade + ".rotation(30)", size, theme: "Day")
        for y in 20..<80 {
            for x in 20..<80 where hypot(Double(x) - 49.5, Double(y) - 49.5) < 28 {
                let (a, b) = (straight.rgb(x, y), turned.rgb(x, y))
                XCTAssertLessThanOrEqual(max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)), 2, "\(x), \(y)")
            }
        }
    }

    func testAMovingGrowingOrFadingGradientKeepsItsPicture() throws {
        func shape(_ size: CGSize, _ t: Affine, _ alpha: Double = 1) throws -> [Float] {
            var canvas = Canvas(t: t, scale: 2)
            canvas.alpha = alpha
            let rect = CGRect(origin: .zero, size: size), (area, corners) = canvas.shaped(rect, Radii())
            let made = try XCTUnwrap(canvas.shape(rect, Radii(), area, corners, center: CGPoint(x: 0.46 * size.width / size.width, y: 0.43), radius: CGSize(width: 0.52 * size.width / size.width, height: 0.51)))
            XCTAssertEqual(made.opacity, Float(alpha))
            XCTAssertFalse(made.transformed)
            return [made.cx, made.cy, made.rx, made.ry, made.a, made.b, made.c, made.d, made.tx, made.ty]
        }
        let still = try shape(CGSize(width: 300, height: 200), Affine())
        XCTAssertEqual(still, [0.46, 0.43, 0.52, 0.51, 1, 0, 0, 1, 0, 0].map { Float(($0 * 1_048_576).rounded() / 1_048_576) })
        for step in 1...40 {
            let part = Double(step) / 7
            XCTAssertEqual(try shape(CGSize(width: 300, height: 200), .translation(part * 13, -part * 31)), still)
            XCTAssertEqual(try shape(CGSize(width: 300 + part * 9, height: 200 - part * 3), .translation(part, part)), still)
            XCTAssertEqual(try shape(CGSize(width: 300, height: 200), Affine.scale(1 + part / 10, 1 + part / 10).then(.translation(part, 0)), 1 / part), still)
        }
    }
    #endif

    func testRingsFollowTheColorsAndStayWiderThanAPoint() {
        let strong = [Ink(1, 1, 1), Ink(0, 0, 0)], faint = [Ink(0.5, 0.5, 0.5), Ink(0.6, 0.6, 0.6)]
        XCTAssertEqual(Canvas.ringCount(30, strong), 30)
        XCTAssertEqual(Canvas.ringCount(60, strong), 60)
        XCTAssertEqual(Canvas.ringCount(90, strong), 64)
        XCTAssertEqual(Canvas.ringCount(90, faint), 30)
        XCTAssertEqual(Canvas.ringCount(30, faint), 16)
    }
}
