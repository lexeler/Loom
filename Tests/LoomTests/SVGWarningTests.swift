import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGWarningTests: XCTestCase {
    private func compile(_ body: String, _ root: String = "viewBox='0 0 100 100'") throws -> (content: VectorContent, warnings: [String]) {
        let (vector, warnings) = try LoomSVG.compile("<svg \(root)>\(body)</svg>", limits: .app)
        return (vector.content, warnings)
    }

    func testWhatCannotBeDrawnWarns() throws {
        let clips = "<clipPath id='g'><g><rect width='5' height='5'/></g></clipPath>"
        for (attributes, warning) in [
            ("style='mix-blend-mode:multiply'", "mix-blend-mode is not supported and is ignored"),
            ("stroke='red' stroke-width='-2'", "a negative stroke-width is ignored"),
            ("clip-path='circle(4px) stroke-box'", "clip-path takes only url(#id); circle(4px) stroke-box is ignored"),
            ("clip-path='url(#g)'", "a <g> in a clipPath is drawn here, but browsers leave it out"),
        ] {
            let (content, warnings) = try compile(clips + "<path d='M0 0h1v1z'/><rect width='9' height='9' \(attributes)/>")
            XCTAssertEqual(warnings, [warning])
            XCTAssertEqual(content.nodes.count, 2, attributes)
        }
        for style in ["mix-blend-mode:normal", "isolation:isolate", "clip-path:none", "clip-path:inherit", "background-color:red"] {
            XCTAssertEqual(try compile("<rect width='9' height='9' style='\(style)'/>").warnings, [], style)
        }
    }

    func testABlendModeWithNothingBelowDoesNotWarn() throws {
        let icon = "<g transform='scale(2)'><g><path d='M0 0h5v5z' style='mix-blend-mode:overlay'/><path d='M0 0h5v5z' fill-opacity='.2'/></g></g>"
        XCTAssertEqual(try compile(icon).warnings, [])
        XCTAssertEqual(try compile(icon + icon).warnings, ["mix-blend-mode is not supported and is ignored"])
    }

    func testABackgroundOfTheDrawingWarns() throws {
        for (style, isIgnored) in [("background-color:#fff", true), ("background:rgb(1,2,3)", true), ("background:transparent", false), ("background-color:none", false), ("enable-background:new 0 0 9 9", false)] {
            XCTAssertEqual(try compile("", "viewBox='0 0 9 9' style='\(style)'").warnings, isIgnored ? ["background-color is not supported and is ignored"] : [], style)
        }
    }

    func testTheRootTurnsAroundItsMiddle() throws {
        func corner(_ root: String) throws -> CGPoint {
            let c = try compile("<rect x='20' y='40' width='100' height='100'/>", root).content
            return CGPoint(x: 20, y: 40).applying(c.transform(c.nodes[0].transform))
        }
        let box = "width='200' height='200' viewBox='20 40 100 100'"
        XCTAssertEqual(try corner("\(box) transform='scale(.5)'"), CGPoint(x: 45, y: 65))
        XCTAssertEqual(try corner("\(box) transform='scale(.5)' transform-origin='0 0'"), CGPoint(x: 20, y: 40))
        XCTAssertEqual(try corner("\(box) transform='translate(10 20)'"), CGPoint(x: 25, y: 50))
        XCTAssertEqual(try corner(box), CGPoint(x: 20, y: 40))
    }
}
