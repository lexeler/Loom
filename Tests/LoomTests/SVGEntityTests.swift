import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGEntityTests: XCTestCase {
    private func compile(_ entities: String, _ body: String, _ root: String = "", limits: VectorLimits = .app) throws -> VectorContent {
        let (vector, warnings) = try LoomSVG.compile("<!DOCTYPE svg PUBLIC '-//W3C//DTD SVG 1.1//EN' 'svg11.dtd' [\(entities)]><svg viewBox='0 0 90 90' \(root)>\(body)</svg>", limits: limits)
        XCTAssertEqual(warnings, [], body)
        return vector.content
    }

    private func fills(_ c: VectorContent) -> [VectorPaint] { c.nodes.filter { !$0.group }.map(\.fill) }

    private let red = VectorPaint.color(0xff00_00ff), blue = VectorPaint.color(0x0000_ffff)

    func testElementsOfAnEntityAreDrawnAtEveryReference() throws {
        let two = "<!ENTITY Two \"\n<rect width='9' height='9' fill='red'/>\n<rect x='9' width='9' height='9' fill='blue'/>\">"
        let c = try compile(two, "<g transform='translate(1)'>&Two;</g>&Two;")
        XCTAssertEqual(fills(c), [red, blue, red, blue])
        XCTAssertEqual(c.nodes.map { c.transform($0.transform).tx }, [1, 1, 0, 0])
        XCTAssertEqual(fills(try compile("\(two)<!ENTITY Four '&Two;<g>&Two;</g>'>", "&Four;")), [red, blue, red, blue])
    }

    func testEntitiesInAttributesAndStyles() throws {
        let names = "<!-- <!ENTITY c \"blue\"> --><!ENTITY c \"#f00\"><!ENTITY c \"blue\"><!ENTITY % p \"x\"><!ENTITY far SYSTEM \"file:///etc/passwd\"><!ENTITY both 'fill:&c;;opacity:1'><!ENTITY amp2 '&amp;'>"
        let shape = "width='9' height='9'"
        XCTAssertEqual(fills(try compile(names, "<rect \(shape) fill='&c;'/><rect \(shape) style='&both;'/><rect \(shape) id='&amp;&amp2;&far;&none;' fill='red'/>")), [red, red, red])
        XCTAssertEqual(fills(try compile(names, "<style>rect { fill: &c; }</style><rect \(shape)/>")), [red])
        XCTAssertEqual(fills(try compile("<!ENTITY ns_svg \"http://www.w3.org/2000/svg\">", "<s:rect \(shape) fill='red'/>", "xmlns='&ns_svg;' xmlns:s='&ns_svg;'")), [red])
    }

    func testPredefinedEntitiesStayWhatTheyAre() throws {
        let declared = "<!ENTITY lt '&#38;#60;'><!ENTITY gt '&#62;'><!ENTITY amp '&#38;#38;'><!ENTITY quot 'x'><!ENTITY apos 'x'><!ENTITY id '&lt;&gt;&amp;&quot;&apos;'>"
        let shape = "<rect id='&lt;&gt;&amp;&quot;&apos;' width='9' height='9' fill='red'/>"
        XCTAssertEqual(fills(try compile(declared, "\(shape)<use href='#&id;'/>")), [red, red])
        XCTAssertEqual(fills(try compile(declared, "<style>g &gt; rect { fill: blue }</style><g><rect width='9' height='9'/></g>")), [blue])
    }

    func testEntitiesCannotGrowWithoutEndOrBreakTheTree() {
        var bomb = "<!ENTITY a0 '<g/><g/><g/><g/>'>"
        for level in 1...12 { bomb += "<!ENTITY a\(level) '" + String(repeating: "&a\(level - 1);", count: 10) + "'>" }
        for limits in [VectorLimits.skinIcon, .untrusted, .app] {
            for body in ["&a12;", "<path d='&a12;'/>", "<style>&a12;</style>"] {
                XCTAssertThrowsError(try compile(bomb, body, limits: limits), body)
            }
        }
        for (entity, body) in [("&e;", "&e;"), ("&e;", "<path d='&e;'/>"), ("<g>", "&e;</g>"), ("</g>", "<g>&e;"), ("</g><g>", "<g>&e;</g>"), ("<g", "&e;/>")] {
            XCTAssertThrowsError(try compile("<!ENTITY e \"\(entity)\">", body), entity)
        }
    }
}
