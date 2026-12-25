import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class PlainViewFadeTests: XCTestCase {
    private func fading(_ document: String) throws -> [String] {
        let view = LoomView(document: try LoomCompiler.compile("state on = false\n\(document)"), frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        view.trust = .app
        view.structuralAnimation = 1
        view.updateNow()
        view.runtime.set("on", .bool(true))
        view.updateNow()
        var ids: [String] = []
        view.runtime.root.forEachDescendant {
            if ($0.renderObject as? LoomLayer)?.animation(forKey: "appear") != nil { ids.append($0.style.id) }
        }
        return ids
    }

    private let rects = "Rect().fill(.blue).frame(width: 40, height: 40).id(\"a\") Rect().fill(.blue).frame(width: 40, height: 40).id(\"b\")"

    func testEachNewViewWithALayerFades() throws {
        XCTAssertEqual(try fading("ZStack { if on { VStack { \(rects) }.id(\"card\") } }"), ["a", "b"])
        XCTAssertEqual(try fading("ZStack { if on { VStack { \(rects) }.background(\"#ff0000\").id(\"card\") } }"), ["card", "a", "b"])
    }

    func testNoneOnAParentWithoutALayerStopsTheFadeOfItsNewViews() throws {
        XCTAssertEqual(try fading("VStack { if on { \(rects) } }.transition(\"none\")"), [])
        XCTAssertEqual(try fading("VStack { ZStack { if on { \(rects) } } }.transition(\"none\")"), [])
        XCTAssertEqual(try fading("VStack { ZStack { if on { \(rects) } }.background(\"#ff0000\") }.transition(\"none\")"), ["a", "b"])
    }
}
