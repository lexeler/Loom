import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGPatternTests: XCTestCase {
    private func compile(_ body: String, limits: VectorLimits = .app, warnings expected: [String] = []) throws -> VectorContent {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 100 100'>\(body)</svg>", limits: limits)
        XCTAssertEqual(warnings, expected, body)
        XCTAssertEqual(try LoomVector.decode(vector.encoded()), vector)
        XCTAssertNil(vector.content.validate(limits))
        return vector.content
    }

    private struct Drawn: Equatable {
        var paint: VectorPaint
        var box: CGRect
    }

    private func drawn(_ c: VectorContent) -> [Drawn] {
        c.nodes.enumerated().filter { !$0.element.group }.map { index, node in
            var transform = c.transform(node.transform)
            for group in c.nodes[..<index].reversed() where group.group && Int(group.end) > index { transform = transform.concatenating(c.transform(group.transform)) }
            let box = c.outlineBox(node).applying(transform)
            func rounded(_ value: CGFloat) -> CGFloat { (value * 1000).rounded() / 1000 }
            return Drawn(paint: node.fill.isNone ? node.stroke : node.fill, box: CGRect(x: rounded(box.minX), y: rounded(box.minY), width: rounded(box.width), height: rounded(box.height)))
        }
    }

    private let red = VectorPaint.color(0xff00_00ff), blue = VectorPaint.color(0x0000_ffff)
    private let dot = "<rect width='5' height='5' fill='red'/>"

    func testTilesCoverTheShapeAndAreClippedToIt() throws {
        let c = try compile("<pattern id='p' patternUnits='userSpaceOnUse' x='5' y='2' width='10' height='20'>\(dot)</pattern><circle cx='20' cy='20' r='10' fill='url(#p)' stroke='blue'/>")
        let xs: [CGFloat] = [5, 15, 25], ys: [CGFloat] = [2, 22]
        XCTAssertEqual(drawn(c), ys.flatMap { y in xs.map { Drawn(paint: red, box: CGRect(x: $0, y: y, width: 5, height: 5)) } } + [Drawn(paint: blue, box: CGRect(x: 10, y: 10, width: 20, height: 20))])
        XCTAssertEqual(c.clips.count, 1)
        XCTAssertEqual(c.outlineBox(c.clipNodes[0]), CGRect(x: 10, y: 10, width: 20, height: 20))
        XCTAssertEqual(c.nodes.filter { $0.clip == 0 }.count, 1)
    }

    func testUnitsOfThePatternAndItsContent() throws {
        let shape = "<rect x='20' y='40' width='40' height='20' fill='url(#p)'/>"
        func tile(_ attributes: String, _ content: String) throws -> [Drawn] { Array(drawn(try compile("<pattern id='p' \(attributes)>\(content)</pattern>\(shape)")).prefix(2)) }
        let boxed = "width='.5' height='100%' x='10%'"
        XCTAssertEqual(try tile(boxed, dot), [Drawn(paint: red, box: CGRect(x: 4, y: 40, width: 5, height: 5)), Drawn(paint: red, box: CGRect(x: 24, y: 40, width: 5, height: 5))])
        XCTAssertEqual(try tile("\(boxed) patternContentUnits='objectBoundingBox'", "<rect width='.25' height='.5' fill='red'/>")[1], Drawn(paint: red, box: CGRect(x: 24, y: 40, width: 10, height: 10)))
        XCTAssertEqual(try tile("\(boxed) patternContentUnits='objectBoundingBox' viewBox='0 0 40 10'", "<rect width='50%' height='100%' fill='red'/>")[1], Drawn(paint: red, box: CGRect(x: 24, y: 47.5, width: 10, height: 5)))
        XCTAssertEqual(try tile("\(boxed) viewBox='0 0 40 10' preserveAspectRatio='none'", dot)[1], Drawn(paint: red, box: CGRect(x: 24, y: 40, width: 2.5, height: 10)))
        XCTAssertEqual(try tile("patternUnits='userSpaceOnUse' width='50%' height='50%'", dot), [Drawn(paint: red, box: CGRect(x: 0, y: 0, width: 5, height: 5)), Drawn(paint: red, box: CGRect(x: 50, y: 0, width: 5, height: 5))])
    }

    func testLinksAndTransforms() throws {
        let shape = "<rect width='20' height='20' fill='url(#p)'/>"
        let base = "<pattern id='a' patternUnits='userSpaceOnUse' width='10' height='20' patternTransform='rotate(90)'>\(dot)</pattern>"
        let turned = [CGRect(x: 15, y: 0, width: 5, height: 5), CGRect(x: 15, y: 10, width: 5, height: 5)].map { Drawn(paint: red, box: $0) }
        XCTAssertEqual(drawn(try compile("\(base)<pattern id='p' href='#a'/>\(shape)")), turned)
        XCTAssertEqual(drawn(try compile("\(base)<pattern id='p' href='#a' patternTransform='wrong'/>\(shape)")), turned)
        XCTAssertEqual(drawn(try compile("\(base)<pattern id='p' href='#a' height='10' patternTransform=''/><g transform='translate(3)'>\(shape)</g>")).map(\.box.origin), [CGPoint(x: 3, y: 0), CGPoint(x: 13, y: 0), CGPoint(x: 3, y: 10), CGPoint(x: 13, y: 10)])
    }

    func testTransformOriginAndDegenerateTransforms() throws {
        func first(_ attributes: String) throws -> CGRect? {
            drawn(try compile("<pattern id='p' patternUnits='userSpaceOnUse' width='100' height='100' \(attributes)>\(dot)</pattern><rect width='100' height='100' fill='url(#p)'/>")).first?.box
        }
        XCTAssertEqual(try first("patternTransform='scale(2)' transform-origin='center'"), CGRect(x: -50, y: -50, width: 10, height: 10))
        XCTAssertEqual(try first("patternTransform='scale(0)'"), CGRect(x: 0, y: 0, width: 5, height: 5))
    }

    func testAMarkerCannotTakeThePattern() throws {
        let body = "<pattern id='p' patternUnits='userSpaceOnUse' width='50' height='50'>\(dot)</pattern><marker id='m'><path d='M0 0h1v1z' fill='context-fill'/></marker><path d='M0 0h9v9z' fill='url(#p)' marker-start='url(#m)'/>"
        XCTAssertEqual(drawn(try compile(body, warnings: ["a gradient or pattern as context paint is ignored"])).count, 1)
    }

    func testContentIsCutAtTheTile() throws {
        let wide = "<rect width='30' height='5' fill='red'/>", shape = "<rect width='20' height='10' fill='url(#p)'/>"
        XCTAssertEqual(try compile("<pattern id='p' patternUnits='userSpaceOnUse' width='10' height='10'>\(wide)</pattern>\(shape)").clips.count, 2)
        XCTAssertEqual(try compile("<pattern id='p' patternUnits='userSpaceOnUse' width='10' height='10' overflow='visible'>\(wide)</pattern>\(shape)", warnings: ["what a pattern draws outside its tile is left out"]).clips.count, 2)
        XCTAssertEqual(try compile("<pattern id='p' patternUnits='userSpaceOnUse' width='10' height='10' overflow='visible'>\(dot)</pattern>\(shape)").clips.count, 1)
    }

    func testTheBoxOfACurveIsTight() throws {
        for (path, width, height) in [("M0 0Q10 20 20 0", 20.0, 10.0), ("M0 0C0 20 20 20 20 0", 20, 15), ("M0 0Q30 0 20 10", 22.5, 10), ("M0 0C10 0 20 0 30 0V5", 30, 5)] {
            let c = try compile("<path d='\(path)'/>"), box = c.outlineBox(c.nodes[0])
            XCTAssertEqual(box.minX, 0, accuracy: 1e-9, path)
            XCTAssertEqual(box.minY, 0, accuracy: 1e-9, path)
            XCTAssertEqual(Double(box.width), width, accuracy: 1e-9, path)
            XCTAssertEqual(Double(box.height), height, accuracy: 1e-9, path)
        }
    }

    func testTurnedTilesCoverEveryPointOnce() throws {
        for turn in ["rotate(30)", "rotate(-77) scale(.5 2)", "skewX(20) translate(3 4)"] {
            let c = try compile("<pattern id='p' patternUnits='userSpaceOnUse' width='10' height='7' patternTransform='\(turn)'><rect width='10' height='7' fill='red'/></pattern><rect x='20' y='30' width='50' height='40' fill='url(#p)'/>")
            let tiles = c.nodes.enumerated().filter { !$0.element.group }.map { index, node in
                c.nodes[..<index].filter { $0.group && Int($0.end) > index }.reversed().reduce(c.transform(node.transform)) { $0.concatenating(c.transform($1.transform)) }.inverted()
            }
            XCTAssertLessThan(tiles.count, 200, turn)
            for step in 0..<400 {
                let point = CGPoint(x: 20.13 + CGFloat(step % 20) * 2.49, y: 30.17 + CGFloat(step / 20) * 1.98)
                let hits = tiles.filter { let p = point.applying($0); return p.x >= 0 && p.x < 10 && p.y >= 0 && p.y < 7 }
                XCTAssertEqual(hits.count, 1, "\(turn) \(point)")
            }
        }
    }

    func testADrawingAtALimitIsDrawnWithoutItsPatterns() throws {
        let ignored = ["patterns need more than the limits allow and are ignored"]
        let pattern = "<pattern id='p' patternUnits='userSpaceOnUse' width='5' height='5'>\(dot)</pattern><rect width='90' height='90' fill='url(#p) blue'/>"
        let c = try compile(pattern + String(repeating: dot, count: 1_500), limits: .untrusted, warnings: ignored)
        XCTAssertEqual(drawn(c).map(\.paint), [blue] + Array(repeating: red, count: 1_500))
        let wide = "<pattern id='p' patternUnits='userSpaceOnUse' width='9' height='9'>\(dot)</pattern>"
        XCTAssertEqual(drawn(try compile(wide + String(repeating: "<rect width='9' height='9' fill='url(#p) blue'/>", count: 17), limits: .skinIcon, warnings: ignored)).map(\.paint), Array(repeating: blue, count: 17))
        XCTAssertThrowsError(try compile(pattern + String(repeating: dot, count: 2_001), limits: .untrusted))
    }

    func testTilesWithoutContentAndExtremeTransforms() throws {
        let empty = "<pattern id='p' patternUnits='userSpaceOnUse' width='.65' height='.65'><g/></pattern>"
        XCTAssertEqual(try compile(empty + String(repeating: "<rect width='99' height='99' fill='url(#p)'/>", count: 2_000), warnings: ["patterns need more than the limits allow and are ignored"]).nodes.count, 0)
        XCTAssertEqual(try compile(empty + "<rect width='99' height='99' fill='url(#p)'/>").nodes.count, 0)
        let extreme = "<pattern id='p' patternUnits='userSpaceOnUse' width='1e-6' height='1e-6' patternTransform='scale(2e7)'>\(dot)</pattern>"
        XCTAssertEqual(drawn(try compile(extreme + "<rect width='50' height='50' fill='url(#p) blue'/>\(dot)", warnings: ["a pattern with an extreme transform is ignored"])).map(\.paint), [blue, red])
    }

    func testOpacityOrderAndFallback() throws {
        let pattern = "<pattern id='p' patternUnits='userSpaceOnUse' width='50' height='50'>\(dot)</pattern>"
        let c = try compile("\(pattern)<rect width='50' height='50' fill='url(#p)' fill-opacity='.5' opacity='.25' stroke='blue' paint-order='stroke'/>")
        XCTAssertEqual(drawn(c).map(\.paint), [blue, red])
        XCTAssertEqual(c.nodes.filter(\.group).map(\.opacity), [0.25, 0.5, 1])
        for empty in ["<pattern id='p' width='1' height='1'/>", "<pattern id='p' height='1'>\(dot)</pattern>", "<pattern id='p' width='-1' height='1'>\(dot)</pattern>"] {
            XCTAssertEqual(drawn(try compile("\(empty)<rect width='9' height='9' fill='url(#p) blue'/>")).map(\.paint), [blue], empty)
            XCTAssertEqual(try compile("\(empty)<rect width='9' height='9' fill='url(#p)'/>").nodes.count, 0, empty)
        }
        XCTAssertEqual(drawn(try compile("<pattern id='p' width='1' height='1'>\(dot)</pattern><path d='M0 5h9' stroke='red' fill='url(#p) blue'/>")).count, 1)
    }

    func testCyclesAndTooManyTiles() throws {
        let inside = "<pattern id='p' patternUnits='userSpaceOnUse' width='50' height='50'><rect width='50' height='50' fill='url(#p) blue'/></pattern><rect width='50' height='50' fill='url(#p)'/>"
        XCTAssertEqual(drawn(try compile(inside, warnings: ["a pattern inside itself is ignored"])).map(\.paint), [blue])
        for size in ["1e-3", "1e-30", ".1"] {
            let fine = "<pattern id='p' patternUnits='userSpaceOnUse' width='\(size)' height='\(size)'>\(dot)</pattern><rect width='90' height='90' fill='url(#p) blue'/>"
            XCTAssertEqual(drawn(try compile(fine, limits: .untrusted, warnings: ["a pattern with too many tiles is ignored"])).map(\.paint), [blue], size)
        }
        let full = "<pattern id='p' patternUnits='userSpaceOnUse' width='10' height='10'>\(String(repeating: dot, count: 40))</pattern><rect width='90' height='90' fill='url(#p) blue'/>"
        let long = "<path fill='red' d='M0 0\(String(repeating: "h1v1", count: 500))z'/>"
        let detailed = "<pattern id='p' patternUnits='userSpaceOnUse' width='10' height='10'>\(long)</pattern><rect width='90' height='90' fill='url(#p) blue'/>"
        XCTAssertEqual(drawn(try compile(detailed, limits: .untrusted, warnings: ["a pattern with too many tiles is ignored"])).map(\.paint), [blue])
        XCTAssertEqual(drawn(try compile(detailed)).count, 81)
        XCTAssertEqual(drawn(try compile(detailed.replacingOccurrences(of: "h1v1", with: "zz"), limits: .untrusted, warnings: ["a pattern with too many tiles is ignored"])).map(\.paint), [blue])
        let picture = "<pattern id='p' width='1' height='1'><image href='a.png'/></pattern><rect width='90' height='90' fill='url(#p) blue'/>"
        XCTAssertEqual(drawn(try compile(picture, warnings: ["images are not supported and are ignored"])).map(\.paint), [blue])
        XCTAssertEqual(drawn(try compile(full, limits: .untrusted, warnings: ["a pattern with too many tiles is ignored"])).map(\.paint), [blue])
    }
}
