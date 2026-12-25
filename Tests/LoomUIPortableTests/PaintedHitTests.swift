import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class PaintedHitTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Host: LoomPaintedHitHost {
        static func localPose(_ e: Element) -> LoomTransform3D? {
            var moved = LoomTransform3D()
            moved.m41 = e.style.offsetX
            moved.m42 = e.style.offsetY
            return moved
        }
        static func inHitShape(_ e: Element, _ p: CGPoint) -> Bool { !e.style.roundHit || inHitCircle(e.frame.size, p) }
    }

    private var session: LoomLayoutSession?

    private func root(_ content: String) throws -> Element {
        let made = LoomLayoutSession(document: try LoomCompiler.compile("""
        ZStack(alignment: .topLeading) {
        \(content)
        }.frame(width: 300, height: 200).id("root")
        """), measurer: Measurer())
        _ = made.layout(in: CGSize(width: 300, height: 200))
        session = made
        return try element("root")
    }

    private func element(_ id: String) throws -> Element {
        let session = try XCTUnwrap(session)
        var match = session.runtime.root.style.id == id ? session.runtime.root : nil
        session.runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return try XCTUnwrap(match)
    }

    func testForegroundFollowsPosedAncestor() throws {
        let tree = try root("""
        VStack { Rect().frame(width: 20, height: 20).aboveNatives() }.offset(x: 30, y: 5).id("parent")
        """)
        let parent = try element("parent")
        Host.notePose(parent, parent.style.offsetX != 0 || parent.style.offsetY != 0)
        XCTAssertFalse(Host.foregroundHit(tree, CGPoint(x: 40, y: 2)))
        XCTAssertTrue(Host.foregroundHit(tree, CGPoint(x: 40, y: 23)))
        XCTAssertFalse(Host.foregroundHit(tree, CGPoint(x: 10, y: 10)))
        XCTAssertTrue(Host.foregroundHit(tree, CGPoint(x: 40, y: 15)))
    }

    func testOnlyPaintedPartsAreHit() throws {
        let root = try root("""
        Rect().background("#000000").frame(width: 100, height: 40).hitThrough()
        Rect().background("#000000").frame(width: 40, height: 40).margin(leading: 150)
        Rect().background("#000000").frame(width: 40, height: 40).margin(leading: 200).opacity(0)
        """)
        XCTAssertFalse(Host.paintedHit(root, CGPoint(x: 50, y: 20)))
        XCTAssertTrue(Host.paintedHit(root, CGPoint(x: 150, y: 0)))
        XCTAssertTrue(Host.paintedHit(root, CGPoint(x: 189, y: 39)))
        XCTAssertFalse(Host.paintedHit(root, CGPoint(x: 190, y: 20)))
        XCTAssertFalse(Host.paintedHit(root, CGPoint(x: 220, y: 20)))
        XCTAssertFalse(Host.paintedHit(root, CGPoint(x: 100, y: 150)))
    }

    func testClipsCutPaintedAndForegroundHits() throws {
        let source = { (clip: String) in """
        ZStack(alignment: .topLeading) {
            Rect().background("#ff0000").frame(width: 40, height: 40).margin(leading: 180).aboveNatives()
        }.frame(width: 100, height: 100)\(clip).id("box")
        """ }
        _ = try root(source(""))
        XCTAssertTrue(Host.paintedHit(try element("box"), CGPoint(x: 190, y: 10)))
        XCTAssertTrue(Host.foregroundHit(try element("box"), CGPoint(x: 190, y: 10)))
        _ = try root(source(".clip()"))
        XCTAssertFalse(Host.paintedHit(try element("box"), CGPoint(x: 190, y: 10)))
        XCTAssertFalse(Host.foregroundHit(try element("box"), CGPoint(x: 190, y: 10)))
    }

    func testForegroundNeedsARaisedElement() throws {
        let root = try root("""
        Rect().background("#ff0000").frame(width: 40, height: 40)
        Rect().background("#ff0000").frame(width: 40, height: 40).margin(leading: 100).aboveNatives()
        """)
        XCTAssertFalse(Host.foregroundHit(root, CGPoint(x: 20, y: 20)))
        XCTAssertTrue(Host.foregroundHit(root, CGPoint(x: 120, y: 20)))
    }

    func testForegroundFollowsTheScrollOffset() throws {
        let root = try root("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().background("#ff0000").frame(width: 40, height: 40).margin(top: 300).aboveNatives()
                Rect().frame(width: 40, height: 400)
            }
        }.frame(width: 300, height: 200).id("scroll")
        """)
        let scroll = try element("scroll")
        let raised = try XCTUnwrap({ () -> Element? in
            var match: Element?
            scroll.forEachDescendant { if $0.style.aboveNatives { match = $0 } }
            return match
        }())
        var origin = CGPoint.zero
        var current: Element? = raised
        while let e = current, e !== scroll {
            if !e.kind.isTransparent { origin = CGPoint(x: origin.x + e.frame.minX, y: origin.y + e.frame.minY) }
            current = e.parent
        }
        let point = CGPoint(x: origin.x + 5, y: origin.y + 5)
        XCTAssertTrue(Host.foregroundHit(root, point))
        scroll.scrollOffset = CGPoint(x: 0, y: 250)
        XCTAssertFalse(Host.foregroundHit(root, point))
        XCTAssertTrue(Host.foregroundHit(root, CGPoint(x: point.x, y: point.y - 250)))
    }

    func testPosesAndHitShapesMoveThePaintedArea() throws {
        _ = try root("""
        Rect().background("#000000").frame(width: 20, height: 20).offset(x: 30, y: 5).id("leaf")
        """)
        let leaf = try element("leaf")
        XCTAssertTrue(Host.paintedHit(leaf, CGPoint(x: 10, y: 10)))
        Host.notePose(leaf, true)
        XCTAssertFalse(Host.paintedHit(leaf, CGPoint(x: 10, y: 10)))
        XCTAssertTrue(Host.paintedHit(leaf, CGPoint(x: 40, y: 15)))
    }

    func testContainersPaintOnlyWithDecoration() throws {
        _ = try root("""
        VStack { Spacer().id("spacer") }.id("plain")
        VStack { }.background("#000000").id("filled")
        VStack { }.border("#000000", width: 1).id("bordered")
        Rect().id("rect")
        """)
        XCTAssertFalse(Host.paintsItself(try element("spacer")))
        XCTAssertFalse(Host.paintsItself(try element("plain")))
        XCTAssertTrue(Host.paintsItself(try element("filled")))
        XCTAssertTrue(Host.paintsItself(try element("bordered")))
        XCTAssertTrue(Host.paintsItself(try element("rect")))
    }

    func testClicksStopAtPaintScrollsAndInteractiveElements() throws {
        _ = try root("""
        VStack { }.id("plain")
        Rect().id("rect")
        Rect().opacity(0).id("clear")
        ScrollView { VStack { } }.id("scroll")
        ZStack { Rect().id("through") }.hitThrough()
        """)
        XCTAssertFalse(Host.stopsClick(try element("plain")) { _ in false })
        XCTAssertTrue(Host.stopsClick(try element("plain")) { _ in true })
        XCTAssertTrue(Host.stopsClick(try element("rect")) { _ in false })
        XCTAssertFalse(Host.stopsClick(try element("clear")) { _ in true })
        XCTAssertTrue(Host.stopsClick(try element("scroll")) { _ in false })
        XCTAssertFalse(Host.stopsClick(try element("through")) { _ in true })
    }
}
