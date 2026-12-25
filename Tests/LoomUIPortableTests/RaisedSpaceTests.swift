import LoomCompiler
import LoomCore
@_spi(LoomDesktop) @testable import LoomUI
import XCTest

final class RaisedSpaceTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var session: LoomLayoutSession!

    private func element(_ id: String, in source: String) throws -> Element {
        session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: Measurer())
        _ = session.layout(in: CGSize(width: 200, height: 200))
        var found: Element?
        session.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found, source)
    }

    private func space(_ source: String, inLists: Bool = true) throws -> String {
        switch LoomRaisedSpace(of: try element("pill", in: source), raisesInLists: inLists) {
        case .root: return "root"
        case let .scroll(scroll): return scroll.style.id
        case nil: return "content"
        }
    }

    private func list(_ kind: String, _ content: String) -> String { "\(kind) { for n in [1] key n { \(content) } }" }

    func testContentOutsideAScrollIsRaisedOverTheScreen() throws {
        XCTAssertEqual(try space("ZStack { VStack { Rect().id(\"pill\").aboveNatives() } }"), "root")
    }

    func testContentOfAVerticalScrollMovesWithIt() throws {
        let pill = "Rect().id(\"pill\").aboveNatives()"
        XCTAssertEqual(try space("ScrollView { VStack { \(pill) } }.id(\"feed\")"), "feed")
        XCTAssertEqual(try space("ScrollView { \(list("List", pill)) }.id(\"feed\")"), "feed")
        XCTAssertEqual(try space("ScrollView { \(list("List", pill)) }.id(\"feed\")", inLists: false), "content")
        XCTAssertEqual(try space("VStack { \(list("List", pill)) }"), "content", "a list without a scroll")
        XCTAssertEqual(try space("ScrollView { ScrollView { VStack { \(pill) } }.id(\"inner\") }.id(\"outer\")"), "content", "two scrolls")
        XCTAssertEqual(try space("ScrollView { ScrollView { \(list("List", pill)) }.id(\"inner\") }.id(\"outer\")"), "content")
        XCTAssertEqual(try space("ScrollView { \(list("List", list("List", pill))) }.id(\"feed\")"), "content", "a list in a list")
        XCTAssertEqual(try space("VStack { \(list("List", "ScrollView { VStack { \(pill) } }.id(\"inner\")")) }"), "content", "a scroll in a list")
    }

    func testAHorizontalScrollKeepsItsContentUnlessItAsksToBeRaised() throws {
        let plain = "Rect().id(\"pill\").aboveNatives()", asking = "Rect().id(\"pill\").aboveNatives(inScroll: true)"
        XCTAssertEqual(try space("ScrollView(.horizontal) { HStack { \(plain) } }"), "content")
        XCTAssertEqual(try space("VStack { \(list("HList", plain)) }"), "content")
        XCTAssertEqual(try space("VStack { \(list("HList", asking)) }"), "root")
        XCTAssertEqual(try space("state page = 0\nVStack { Pager(selection: $page) { VStack { \(asking) } } }"), "content")
        XCTAssertEqual(try space("ScrollView(.horizontal) { HStack { \(asking) } }"), "root")
        XCTAssertEqual(try space("ScrollView { ScrollView(.horizontal) { HStack { \(asking) } } }.id(\"feed\")"), "content")
        XCTAssertEqual(try space("ScrollView(.horizontal) { ScrollView { VStack { \(asking) } }.id(\"feed\") }"), "content")
    }

    func testAScrollRaisesItsContentOnlyWhenTheViewAllowsIt() throws {
        func space(_ source: String, inScrolls: Bool, lifts: Bool = false, down: Bool = true) throws -> String {
            switch LoomRaisedSpace.aboveNatives(try element("pill", in: source), inScrolls: inScrolls, liftsOverMedia: lifts, scrollsDown: { _ in down }) {
            case .root: return "root"
            case let .scroll(scroll): return scroll.style.id
            case nil: return "content"
            }
        }
        let pill = "Rect().id(\"pill\").aboveNatives()", feed = "ScrollView { VStack { \(pill) } }.id(\"feed\")", rows = "ScrollView { \(list("List", pill)) }.id(\"feed\")"
        XCTAssertEqual(try [false, true].map { try space("VStack { \(pill) }", inScrolls: $0) }, ["root", "root"])
        XCTAssertEqual(try [false, true].map { try space(feed, inScrolls: $0) }, ["content", "feed"])
        XCTAssertEqual(try space(feed, inScrolls: true, down: false), "content")
        XCTAssertEqual(try [false, true].map { try space(rows, inScrolls: true, lifts: $0) }, ["content", "feed"])
        XCTAssertEqual(try space(rows, inScrolls: false, lifts: true), "content")
    }

    func testContentOverMediaNeedsAPlainScrollThatScrollsDown() throws {
        func scroll(_ source: String, down: Bool = true) throws -> String? {
            LoomRaisedSpace.overMedia(try element("pill", in: source)) { _ in down }?.style.id
        }
        let pill = "Rect().id(\"pill\")"
        XCTAssertEqual(try scroll("ScrollView { \(list("List", pill)) }.id(\"feed\")"), "feed")
        XCTAssertNil(try scroll("ScrollView { VStack { \(pill) } }.id(\"feed\")", down: false))
        XCTAssertNil(try scroll("VStack { \(pill) }"))
        XCTAssertNil(try scroll("ScrollView { \(list("HList", pill)) }.id(\"feed\")"))
        XCTAssertNil(try scroll("ScrollView { ScrollView(.horizontal) { HStack { \(pill) } } }.id(\"feed\")"))
        XCTAssertEqual(try scroll("ScrollView(.horizontal) { ScrollView { VStack { \(pill) } }.id(\"feed\") }"), "feed")
        XCTAssertEqual(try scroll("ScrollView { ScrollView { VStack { \(pill) } }.id(\"inner\") }.id(\"outer\")"), "inner")
        XCTAssertNil(try scroll("ScrollView { VStack { \(pill) } }.id(\"feed\").aboveNatives()"))
        XCTAssertNil(try scroll("ZStack { ScrollView { VStack { \(pill) } }.id(\"feed\") }.aboveNatives()"))
        XCTAssertEqual(try scroll("ScrollView { VStack { \(pill) }.aboveNatives() }.id(\"feed\")"), "feed")
    }
}
