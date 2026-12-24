import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGShapeRulesTests: XCTestCase {
    private func compile(_ body: String, _ root: String = "viewBox='0 0 100 100'", warnings expected: [String] = []) throws -> VectorContent {
        let (vector, warnings) = try LoomSVG.compile("<svg \(root)>\(body)</svg>", limits: .app)
        XCTAssertEqual(warnings, expected, body)
        XCTAssertNil(vector.content.validate(.app), body)
        return vector.content
    }

    private func bounds(_ c: VectorContent) throws -> CGRect {
        let node = try XCTUnwrap(c.nodes.first { !$0.group }), t = c.transform(node.transform)
        let points = stride(from: Int(node.pointStart), to: c.points.count, by: 2).map { CGPoint(x: CGFloat(c.points[$0]), y: CGFloat(c.points[$0 + 1])).applying(t) }
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    func testRemIsTheFontSizeOfTheRoot() throws {
        let rem = "<g font-size='3'><rect font-size='5' x='1rem' width='2rem' height='1em'/></g>"
        XCTAssertEqual(try bounds(compile(rem, "viewBox='0 0 100 100' font-size='10'")), CGRect(x: 10, y: 0, width: 20, height: 5))
        XCTAssertEqual(try bounds(compile(rem, "viewBox='0 0 100 100' style='font-size:2rem'")), CGRect(x: 32, y: 0, width: 64, height: 5))
        XCTAssertEqual(try bounds(compile(rem)), CGRect(x: 16, y: 0, width: 32, height: 5))
        XCTAssertEqual(try bounds(compile("<g font-size='2rem'><rect width='1em' height='1rem'/></g>", "viewBox='0 0 100 100' font-size='10'")), CGRect(x: 0, y: 0, width: 20, height: 10))
        XCTAssertEqual(try compile("", "width='2rem' height='1rem' font-size='10'").width, 20)
    }

    func testASymbolMovesByItsOwnPosition() throws {
        let symbol = "<symbol id='s' x='40' y='20%'><rect width='9' height='9'/></symbol>"
        XCTAssertEqual(try bounds(compile(symbol + "<use href='#s'/>")), CGRect(x: 40, y: 20, width: 9, height: 9))
        XCTAssertEqual(try bounds(compile(symbol + "<use href='#s' x='1' y='2'/>")), CGRect(x: 41, y: 22, width: 9, height: 9))
        XCTAssertEqual(try bounds(compile("<symbol id='s' x='10' viewBox='0 0 2 2' width='20' height='20'><rect width='1' height='1'/></symbol><use href='#s'/>")), CGRect(x: 10, y: 0, width: 10, height: 10))
    }

    func testANegativeRadiusTakesTheOtherOne() throws {
        for radii in ["rx='-8' ry='5'", "rx='5' ry='-1%'", "rx='5'", "ry='5'"] {
            XCTAssertEqual(try bounds(compile("<ellipse cx='10' cy='10' \(radii)/>")), CGRect(x: 5, y: 5, width: 10, height: 10), radii)
        }
        for radii in ["rx='-5' ry='-5'", "rx='0' ry='5'", "rx='-5' ry='0'"] {
            XCTAssertEqual(try compile("<ellipse \(radii)/>").nodes.count, 0, radii)
        }
    }

    func testAPathLengthOfZeroStretchesTheDashesWithoutEnd() throws {
        func dashes(_ attributes: String) throws -> [Float] {
            let c = try compile("<path d='M0 0H80V20' stroke='red' \(attributes)/>")
            return Array(c.dashes[Int(c.nodes[0].dashStart)..<Int(c.nodes[0].dashStart + c.nodes[0].dashCount)])
        }
        XCTAssertEqual(try dashes("stroke-dasharray='10 10' pathLength='0'"), [])
        XCTAssertEqual(try dashes("stroke-dasharray='0 10' stroke-dashoffset='3' pathLength='0'"), [0, 101])
        XCTAssertEqual(try dashes("stroke-dasharray='0 0 5 1' pathLength='0'"), [])
        XCTAssertEqual(try dashes("stroke-dasharray='10 5' pathLength='50'"), [20, 10])
        XCTAssertEqual(try dashes("stroke-dasharray='10 5' pathLength='-1'"), [10, 5])
    }

    func testADrawingWithoutASizeSaysWhatIsLost() throws {
        let tall = "<rect x='20' y='20' width='160' height='160'/>"
        XCTAssertEqual(try compile(tall, "", warnings: ["without a viewBox the size is 300 x 150, and the drawing reaches outside"]).viewBox, [0, 0, 300, 150])
        XCTAssertEqual(try compile(tall, "height='40'", warnings: ["without a viewBox the size is 300 x 40, and the drawing reaches outside"]).viewBox, [0, 0, 300, 40])
        XCTAssertEqual(try compile(tall, "height='180'").viewBox, [0, 0, 300, 180])
        XCTAssertEqual(try compile(tall, "width='60' height='40'").viewBox, [0, 0, 60, 40])
        XCTAssertEqual(try compile(tall, "viewBox='0 0 5 6'").viewBox, [0, 0, 5, 6])
        XCTAssertEqual(try compile("<rect width='9' height='9'/>", "").viewBox, [0, 0, 300, 150])
        XCTAssertEqual(try compile("<path d='M150000 0h9v9z'/>", "width='200000'").width, 100_000)
    }

    func testABrokenSizeIsRefusedBeforeAnythingElse() {
        for (root, path) in [("font-size='1e308em' width='0em'", "M0 0h9v9z"), ("width='-1e19'", "M2e15 0h9v9z"), ("height='1e308pt'", "M0 0h9v9z"), ("width='-1e308em' font-size='1e300'", "M0 0h9v9z")] {
            XCTAssertThrowsError(try LoomSVG.compile("<svg \(root)><path d='\(path)'/></svg>"), root)
        }
    }
}
