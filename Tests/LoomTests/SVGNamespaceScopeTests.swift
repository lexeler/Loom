import LoomCompiler
import LoomCore
import XCTest

final class SVGNamespaceScopeTests: XCTestCase {
    private let link = "http://www.w3.org/1999/xlink"
    private let svg = "http://www.w3.org/2000/svg"
    private let definitions = "<defs><rect id='r' width='3' height='3'/></defs>"

    private func fills(_ rootAttributes: String, _ body: String) throws -> [VectorPaint] {
        let result = try LoomSVG.compile("<svg viewBox='0 0 10 10' \(rootAttributes)>\(definitions)\(body)</svg>")
        return result.vector.content.nodes.map(\.fill)
    }

    func testConcurrentAndNestedXLinkAliasesDrawEveryUse() throws {
        let expected: [VectorPaint] = [.color(0x0000ffff), .color(0xff0000ff)]
        let blue = "<use b:href='#r' fill='blue'/>"
        let red = "<use a:href='#r' fill='red'/>"
        XCTAssertEqual(try fills("xmlns:a='\(link)' xmlns:b='\(link)'", blue + red), expected)
        XCTAssertEqual(try fills("xmlns:a='\(link)'", "<g xmlns:b='\(link)'>\(blue)</g>" + red), expected)
        XCTAssertEqual(try fills("xmlns:a='\(link)'", "<use xmlns:b='\(link)' b:href='#r' fill='blue'/>" + red), expected)
    }

    func testXLinkRebindingDoesNotChangeTheFollowingSibling() throws {
        for prefix in ["a", "xlink"] {
            let drawing = "<use \(prefix):href='#r' fill='red'/>"
            let shadow = "<g xmlns:\(prefix)='urn:legend'>\(drawing)</g>"
            XCTAssertEqual(try fills("xmlns:\(prefix)='\(link)'", shadow + drawing), [.color(0xff0000ff)])
        }
        XCTAssertEqual(try fills("xmlns:a='\(link)'", "<use a:href='#absent' href='#r' fill='blue'/>"),
                       [.color(0x0000ffff)])
    }

    func testElementPrefixBindingsAreOnlyInheritedByTheirDescendants() throws {
        let red = "<s:rect width='1' height='1' fill='red'/>"
        XCTAssertEqual(try fills("xmlns:s='\(svg)'", "<g xmlns:s='urn:legend'>\(red)</g>" + red),
                       [.color(0xff0000ff)])
        XCTAssertEqual(try fills("xmlns:s='urn:legend'",
                                 "<s:rect xmlns:s='\(svg)' width='1' height='1' fill='blue'/>" + red),
                       [.color(0x0000ffff)])
    }

    func testElementsOfAnotherDefaultNamespaceAreNotDrawn() throws {
        let blue = "<rect width='1' height='1' fill='blue'/>", red = "<s:rect width='1' height='1' fill='red'/>"
        let only: [VectorPaint] = [.color(0xff0000ff)]
        XCTAssertEqual(try fills("xmlns='\(svg)' xmlns:s='\(svg)'", "<s:g xmlns='urn:other'>\(blue + red)</s:g>"), only)
        XCTAssertEqual(try fills("xmlns:s='\(svg)'", "<s:g xmlns='urn:other'><g xmlns='\(svg)'>\(red)</g>\(blue)</s:g>"), only)
        for home in ["https://www.w3.org/2000/svg", "urn:other", ""] {
            XCTAssertEqual(try fills("xmlns='\(home)'", "<g xmlns='\(home)'>\(blue)</g><g xmlns='\(svg)'>\(blue)</g>"), [.color(0x0000ffff), .color(0x0000ffff)], home)
        }
    }

    func testAStyleElementOfAPageCounts() throws {
        let shape = "<rect width='1' height='1'/>", rule = "rect { fill: blue }"
        XCTAssertEqual(try fills("xmlns='\(svg)'", "<style xmlns='http://www.w3.org/1999/xhtml'>\(rule)</style>\(shape)"), [.color(0x0000ffff)])
        XCTAssertEqual(try fills("xmlns='\(svg)'", "<style xmlns='urn:other'>\(rule)</style>\(shape)"), [.color(0x000000ff)])
    }
}
