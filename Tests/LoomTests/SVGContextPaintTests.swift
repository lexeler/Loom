import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGContextPaintTests: XCTestCase {
    private let red = VectorPaint.color(0xff00_00ff), green = VectorPaint.color(0x0080_00ff), blue = VectorPaint.color(0x0000_ffff)
    private let shape = "<rect id='r' width='9' height='9' fill='context-stroke' stroke='context-fill'/>"

    private func paints(_ definitions: String, _ body: String, warnings expected: [String] = []) throws -> [[VectorPaint]] {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 90 90'><defs>\(definitions)</defs>\(body)</svg>")
        XCTAssertEqual(warnings, expected, body)
        return vector.content.nodes.filter { !$0.group }.map { [$0.fill, $0.stroke] }
    }

    func testUseGivesItsPaintsToTheContent() throws {
        XCTAssertEqual(try paints(shape, "<use href='#r' fill='blue' stroke='green'/><use href='#r' fill='red' stroke='blue'/>"), [[green, blue], [blue, red]])
        XCTAssertEqual(try paints(shape, "<g color='red' fill='currentColor' stroke='green'><use href='#r' color='blue'/></g>"), [[green, blue]])
        XCTAssertEqual(try paints(shape, "<use href='#r' stroke='currentColor'/>"), [[.current, .color(0xff)]])
        XCTAssertEqual(try paints("<symbol id='s'><g fill='context-fill'>\(shape)<path d='M0 0h1v1z'/></g></symbol>", "<use href='#s' fill='blue'/>"), [[.none, blue], [blue, .none]])
        XCTAssertEqual(try paints("", shape), [])
    }

    func testNestedUseTakesTheClosestPaints() throws {
        XCTAssertEqual(try paints("\(shape)<use id='u' href='#r' fill='blue' stroke='green'/>", "<use href='#u' fill='red' stroke='red'/>"), [[green, blue]])
        XCTAssertEqual(try paints("\(shape)<use id='u' href='#r' fill='context-fill' stroke='context-stroke'/>", "<use href='#u' fill='blue' stroke='green'/><use href='#r' fill='red'/>"), [[green, blue], [.none, red]])
        let marker = "<marker id='m' overflow='visible'><path d='M0 0h1v1z' fill='context-stroke' stroke='context-fill'/></marker><path id='p' d='M5 5h9' fill='green' stroke='context-fill' marker-start='url(#m)'/>"
        XCTAssertEqual(try paints(marker, "<use href='#p' fill='blue' stroke='red'/>"), [[green, blue], [blue, green]])
    }

    func testAGradientAsContextPaintWarns() throws {
        let gradient = "<linearGradient id='g'><stop stop-color='red'/><stop offset='1'/></linearGradient>"
        XCTAssertEqual(try paints(shape + gradient, "<use href='#r' fill='url(#g)' stroke='green'/>", warnings: ["a gradient or pattern as context paint in <use> is ignored"]), [[green, .none]])
        XCTAssertEqual(try paints(shape + gradient, "<use href='#r' color='blue' fill='url(#none) currentColor' stroke='green'/>"), [[green, blue]])
    }
}
