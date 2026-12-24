import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGGradientRulesTests: XCTestCase {
    private func gradient(_ definitions: String, limits: VectorLimits = .app) throws -> (gradient: VectorGradient, content: VectorContent) {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 100 50'>\(definitions)<rect width='9' height='9' fill='url(#g)'/></svg>", limits: limits)
        XCTAssertEqual(warnings, [])
        return (try XCTUnwrap(vector.content.gradients.first), vector.content)
    }

    private let stops = "<stop stop-color='red'/><stop offset='1' stop-color='blue'/>"

    func testGeometryOnlyComesFromAGradientOfTheSameKind() throws {
        let line = try gradient("<radialGradient id='a' y2='1' spreadMethod='reflect'>\(stops)</radialGradient><linearGradient id='g' href='#a' x2='.7'/>").gradient
        XCTAssertEqual(line.coords, [0, 0, 0.7, 0])
        XCTAssertEqual(line.spread, 1)
        let circle = try gradient("<linearGradient id='a' cx='1'>\(stops)</linearGradient><radialGradient id='g' href='#a'/>").gradient
        XCTAssertEqual(circle.coords, [0.5, 0.5, 0.5, 0.5, 0.5, 0])
        let through = try gradient("<linearGradient id='a' x2='.25'>\(stops)</linearGradient><radialGradient id='b' href='#a' x2='.5'/><linearGradient id='g' href='#b'/>").gradient
        XCTAssertEqual(through.coords, [0, 0, 0.25, 0])
    }

    func testAnInvalidValueLeavesTheLinkedOne() throws {
        let upright = "<linearGradient id='a' x2='0' y2='1' gradientTransform='rotate(90)'>\(stops)</linearGradient>"
        for value in ["none", "invalid", "rotate(", "scale(1 2 3)"] {
            let (g, c) = try gradient("\(upright)<linearGradient id='g' href='#a' x2='wide' y2='nan' gradientTransform='\(value)'/>")
            XCTAssertEqual(g.coords, [0, 0, 0, 1], value)
            XCTAssertEqual(c.transform(g.transform).b, 1, accuracy: 1e-6, value)
        }
        XCTAssertEqual(try gradient("\(upright)<linearGradient id='g' href='#a' gradientTransform=''/>").gradient.transform, -1)
    }

    func testTransformOriginMovesTheGradientTransform() throws {
        for (units, origin, x, y) in [("objectBoundingBox", ".5 .5", -0.5, -0.5), ("objectBoundingBox", "center", -0.5, -0.5), ("userSpaceOnUse", "center", -50, -25), ("userSpaceOnUse", "10% 10px", -10, -10)] {
            let (g, c) = try gradient("<linearGradient id='g' gradientUnits='\(units)' gradientTransform='scale(2)' transform-origin='\(origin)'>\(stops)</linearGradient>")
            XCTAssertEqual(c.transform(g.transform), CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: x, ty: y), "\(units) \(origin)")
        }
        let linked = try gradient("<linearGradient id='a' gradientTransform='scale(2)'>\(stops)</linearGradient><linearGradient id='g' href='#a' transform-origin='center'/>")
        XCTAssertEqual(linked.content.transform(linked.gradient.transform), CGAffineTransform(scaleX: 2, y: 2))
    }

    func testInheritedStopColorComesFromTheGradient() throws {
        let green: UInt32 = 0x0080_00ff
        XCTAssertEqual(try gradient("<linearGradient id='g' stop-color='green'><stop stop-color='red'/><stop offset='1' stop-color='inherit'/></linearGradient>").gradient.colors, [0xff00_00ff, green])
        XCTAssertEqual(try gradient("<g stop-color='green'><linearGradient id='g' stop-color='inherit'><stop stop-color='red'/><stop offset='1' style='stop-color:inherit'/></linearGradient></g>").gradient.colors, [0xff00_00ff, green])
        XCTAssertEqual(try gradient("<g stop-color='green'><linearGradient id='g'><stop stop-color='red'/><stop offset='1' stop-color='inherit'/></linearGradient></g>").gradient.colors, [0xff00_00ff, 0xff])
    }

    func testCurrentColorOfAStopIsTheColorOfTheDrawing() throws {
        let stops = "<stop stop-color='currentColor'/><stop offset='1' color='lime' stop-color='currentColor'/>"
        XCTAssertEqual(try gradient("<g color='red'><linearGradient id='g'>\(stops)</linearGradient></g>").gradient.colors, [0xff00_00ff, 0x00ff_00ff])
        let plain = try LoomSVG.compile("<svg viewBox='0 0 9 9'><linearGradient id='g'>\(stops)</linearGradient><rect width='9' height='9' fill='url(#g)'/></svg>")
        XCTAssertEqual(plain.vector.content.gradients.first?.colors, [0xff, 0x00ff_00ff])
        XCTAssertEqual(plain.warnings, ["currentColor in gradient stops draws black without a color in the drawing"])
    }

    func testLinearRGBAddsStopsAlongTheCurve() throws {
        func color(_ g: VectorGradient, at offset: Float) -> [Float] {
            let next = g.offsets.firstIndex { $0 >= offset } ?? 0, previous = max(0, next - 1)
            let span = g.offsets[next] - g.offsets[previous], t = span > 0 ? (offset - g.offsets[previous]) / span : 0
            return [24, 16, 8, 0].map { (shift: UInt32) in
                Float(g.colors[previous] >> shift & 0xff) * (1 - t) + Float(g.colors[next] >> shift & 0xff) * t
            }
        }
        let wide = "<stop stop-color='red' stop-opacity='.5'/><stop offset='1' stop-color='lime'/>"
        let (g, c) = try gradient("<defs color-interpolation='linearRGB'><linearGradient id='g'>\(wide)</linearGradient></defs>")
        XCTAssertNil(c.validate(.app))
        XCTAssertEqual(g.offsets, g.offsets.sorted())
        for step in 0...100 {
            let t = Double(step) / 100
            func curve(_ v: Double) -> Float {
                let power: Double = 1.055 * pow(v, 1 / 2.4)
                let encoded: Double = v <= 0.0031308 ? v * 12.92 : power - 0.055
                return Float(encoded * 255)
            }
            for (drawn, exact) in zip(color(g, at: Float(t)), [curve(1 - t), curve(t), 0, Float(128 + 127 * t)]) {
                XCTAssertEqual(drawn, exact, accuracy: 4, "\(step)")
            }
        }
        XCTAssertEqual(try gradient("<linearGradient id='g' color-interpolation='linearRGB'>\(wide)</linearGradient>", limits: .skinIcon).gradient.offsets.count, 16)
        XCTAssertEqual(try gradient("<g color-interpolation='linearRGB'><linearGradient id='g' color-interpolation='sRGB'>\(wide)</linearGradient></g>").gradient.offsets.count, 2)
        XCTAssertEqual(try gradient("<linearGradient id='g' color-interpolation='linearRGB'><stop stop-color='red'/><stop offset='.5' stop-color='red'/><stop offset='.5' stop-color='lime'/><stop offset='1' stop-color='lime'/></linearGradient>").gradient.offsets.count, 4)
    }
}
