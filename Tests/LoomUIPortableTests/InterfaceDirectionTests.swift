#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class InterfaceDirectionTests: XCTestCase {
    private static let row = """
    HStack(spacing: 0) { Rect().frame(width: 30, height: 10).id("first") if env.rtl { Rect().frame(width: 10, height: 10).id("turned") } Spacer() }.fillWidth()
    """
    private let window = LoomViewWindow(size: CGSize(width: 400, height: 300))

    override func tearDown() {
        LoomView.setInterfaceRightToLeft(false)
        super.tearDown()
    }

    private func view(_ source: String = row, rendersInitially: Bool = true) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100),
                 trust: .app, rendersInitially: rendersInitially)
    }

    private func left(_ view: LoomView, _ id: String = "first") throws -> CGFloat { view.rect(of: try XCTUnwrap(view.element(id: id))).minX }

    func testANewViewStartsInTheDirectionOfTheInterface() throws {
        LoomView.setInterfaceRightToLeft(true)
        let view = try view()
        XCTAssertEqual(view.userInterfaceLayoutDirection, .rightToLeft)
        XCTAssertEqual(try left(view), 70)
        XCTAssertNotNil(view.element(id: "turned"))
        XCTAssertEqual(view.renderPasses, 1)
    }

    func testOpenViewsTurnWithTheInterfaceAndBack() throws {
        let shown = try view(), loose = try view(), waiting = try view(rendersInitially: false)
        window.root.addSubview(shown)
        for (rightToLeft, x) in [(true, CGFloat(70)), (false, 0), (true, 70)] {
            LoomView.setInterfaceRightToLeft(rightToLeft)
            for view in [shown, loose] {
                XCTAssertEqual(view.userInterfaceLayoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
                XCTAssertEqual(try left(view), x)
                XCTAssertEqual(view.element(id: "turned") != nil, rightToLeft)
            }
            let passes = shown.renderPasses
            LoomView.setInterfaceRightToLeft(rightToLeft)
            XCTAssertEqual(shown.renderPasses, passes)
        }
        XCTAssertEqual(waiting.renderPasses, 0)
        waiting.updateNow()
        XCTAssertEqual(try left(waiting), 70)
    }

    func testAViewWithItsOwnDirectionKeepsIt() throws {
        let fixed = try view(), next = try LoomCompiler.compile("VStack { " + Self.row + " }")
        fixed.userInterfaceLayoutDirection = .leftToRight
        LoomView.setInterfaceRightToLeft(true)
        XCTAssertEqual(try left(fixed), 0)
        fixed.update(context: fixed.context, document: next)
        XCTAssertEqual(fixed.userInterfaceLayoutDirection, .leftToRight)
        XCTAssertEqual(try left(fixed), 0)
        fixed.userInterfaceLayoutDirection = .rightToLeft
        LoomView.setInterfaceRightToLeft(false)
        XCTAssertEqual(try left(fixed), 70)
    }

    func testANewDocumentOfAnOpenViewKeepsTheDirectionOfTheInterface() throws {
        let view = try view()
        LoomView.setInterfaceRightToLeft(true)
        view.update(context: view.context, document: try LoomCompiler.compile("VStack { " + Self.row + " }"))
        XCTAssertEqual(try left(view), 70)
        XCTAssertNotNil(view.element(id: "turned"))
    }

    func testADocumentInALayerStaysLeftToRightAsOnTheMac() throws {
        func host() throws -> LoomLayerHost { LoomLayerHost(document: try LoomCompiler.compile(Self.row), size: CGSize(width: 100, height: 20), trust: .app) }
        func left(_ host: LoomLayerHost) throws -> CGFloat { host.frame(of: try XCTUnwrap(host.element(id: "first"))).minX }
        let open = try host()
        LoomView.setInterfaceRightToLeft(true)
        XCTAssertEqual(try [left(open), left(host())], [0, 0])
    }

    func testDocumentsForLayersAreMadeOnAnyThread() throws {
        let document = try LoomCompiler.compile(Self.row), context = LoomUIContext(theme: .light, localize: { $0 })
        DispatchQueue.concurrentPerform(iterations: 2000) { _ in
            _ = LoomLayerHost(document: document, context: context, size: CGSize(width: 100, height: 20), trust: .app)
        }
        LoomView.setInterfaceRightToLeft(true)
        XCTAssertEqual(try left(view()), 70)
    }

    func testAnOpenListStaysAtItsRowAndAStripReturnsToItsStart() throws {
        let view = try view("""
        VStack(spacing: 0) {
            ScrollView(.horizontal) { HStack(spacing: 0) { for card in range(0, 10) { Rect().frame(width: 40, height: 20).id("card" + str(card)) } } }.frame(width: 100, height: 20).id("strip")
            ScrollView { VStack(spacing: 0) { for row in range(0, 30) { HStack(spacing: 0) { Rect().frame(width: 30, height: 20).id("row" + str(row)) Spacer() }.fillWidth() } } }.frame(width: 100, height: 80).id("list")
        }
        """)
        let strip = try XCTUnwrap(view.element(id: "strip")), list = try XCTUnwrap(view.element(id: "list"))
        strip.scrollOffset.x = 40
        list.scrollOffset.y = 100
        view.updateNow()
        XCTAssertEqual(try left(view, "card1"), 0)
        let top = view.rect(of: try XCTUnwrap(view.element(id: "row5"))).minY
        LoomView.setInterfaceRightToLeft(true)
        XCTAssertEqual(try left(view, "card0"), 60)
        XCTAssertEqual(try left(view, "row5"), 70)
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "row5"))).minY, top)
        LoomView.setInterfaceRightToLeft(false)
        XCTAssertEqual(try left(view, "card0"), 0)
    }

    func testOpenSectionsMoveOver() {
        let pages = (0 ..< 3).map { _ in LoomHostView(frame: .zero) }
        let sections = LoomSections(frame: CGRect(x: 0, y: 0, width: 400, height: 300), pages: pages, selected: 1)
        window.root.addSubview(sections.view)
        sections.select(2, animated: true)
        XCTAssertEqual(pages[1].frame.minX, -400)
        LoomView.setInterfaceRightToLeft(true)
        sections.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(pages[2].frame.minX, 0)
        XCTAssertNil(pages[1].superview)
        sections.select(1, animated: false)
        sections.select(0, animated: true)
        XCTAssertEqual(pages[1].frame.minX, -400)
    }

    func testAnOpenSplitMovesItsListToTheOtherSide() {
        let list = Pane(), chat = Pane(), split = LoomSplit(frame: CGRect(x: 0, y: 0, width: 1000, height: 300))
        split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
        split.insert(pane: list, proportion: LoomSplitProportion(min: 300, max: 300), at: 0)
        split.insert(pane: chat, proportion: LoomSplitProportion(min: 380, max: .greatestFiniteMagnitude), at: 1)
        split.layout()
        for (rightToLeft, x) in [(true, CGFloat(700)), (false, 0)] {
            LoomView.setInterfaceRightToLeft(rightToLeft)
            split.layoutSubtreeIfNeeded()
            XCTAssertEqual(list.splitPaneView.convert(list.splitPaneView.bounds, to: split.view).minX, x)
        }
        split.userInterfaceLayoutDirection = .leftToRight
        LoomView.setInterfaceRightToLeft(true)
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(list.splitPaneView.convert(list.splitPaneView.bounds, to: split.view).minX, 0)
    }

    private final class Pane: LoomSplitPane {
        let splitPaneSlot = LoomSplitSlot(LoomHostView(frame: CGRect(x: 0, y: 0, width: 100, height: 300)))
        func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) {}
        func splitPaneDidAppear(_ animated: Bool) {}
        func splitPaneDidDisappear(_ animated: Bool) {}
    }
}
#endif
