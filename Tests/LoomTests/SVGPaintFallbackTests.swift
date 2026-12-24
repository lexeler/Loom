import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGPaintFallbackTests: XCTestCase {
    private func shape(_ body: String) throws -> (node: VectorNode, warnings: [String]) {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 100 100'>\(body)</svg>", limits: .app)
        return (try XCTUnwrap(vector.content.nodes.first { !$0.group }), warnings)
    }

    private let green = VectorPaint.color(0x0080_00ff)
    private let box = "<linearGradient id='g'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient>"

    func testAGradientWithoutStopsLeavesTheFallback() throws {
        XCTAssertEqual(try shape("<linearGradient id='g'/><rect width='9' height='9' fill='url(#g) green'/>").node.fill, green)
        XCTAssertEqual(try shape("<radialGradient id='g'/><rect width='9' height='9' color='green' fill='url(#g) currentColor'/>").node.fill, green)
        XCTAssertEqual(try shape("<linearGradient id='g'/><rect width='9' height='9' stroke='red' fill='url(#g)'/>").node.fill, .none)
    }

    func testABoxGradientOnALineLeavesTheFallback() throws {
        for line in ["<line x1='5' y1='1' x2='5' y2='9' stroke='url(#g) green'/>", "<path d='M1 5H9' stroke='url(#g) green'/>", "<path d='M1 5H9' color='green' stroke='url(#g) currentColor'/>"] {
            XCTAssertEqual(try shape(box + line).node.stroke, green, line)
        }
        XCTAssertEqual(try shape(box + "<path d='M1 5L9 6' stroke='url(#g) green'/>").node.stroke, .gradient(0))
        XCTAssertEqual(try shape(box.replacingOccurrences(of: "id=", with: "gradientUnits='userSpaceOnUse' id=") + "<path d='M1 5H9' stroke='url(#g) green'/>").node.stroke, .gradient(0))
    }

    func testAPaintWithAnythingElseBehindItIsInvalid() throws {
        for paint in ["green icc-color(acmecmyk, 0.11, 0.48)", "url(#g) green icc-color(acmecmyk, 0.11, 0.48)", "url(#g) wide"] {
            let (node, warnings) = try shape(box + "<g fill='#00f'><rect width='9' height='9' fill='\(paint)'/></g>")
            XCTAssertEqual(node.fill, .color(0x0000_ffff), paint)
            XCTAssertEqual(warnings, ["unknown paint \(paint.prefix(32))"])
        }
        for paint in ["url(#g)", "url(#g) none", " url(&quot;#g&quot;)  red "] {
            XCTAssertEqual(try shape(box + "<rect width='9' height='9' fill='\(paint)'/>").node.fill, .gradient(0), paint)
        }
    }
}
