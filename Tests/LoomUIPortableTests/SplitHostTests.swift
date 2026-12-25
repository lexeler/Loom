#if LOOM_PORTABLE
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class SplitHostTests: XCTestCase {
    private final class Pane: LoomSplitPane {
        let splitPaneSlot: LoomSplitSlot
        var slot: (CGFloat, CGFloat) = (0, 0) { didSet { layouts += 1 } }
        var layouts = 0, events: [String] = []
        init(width: CGFloat = 100) { splitPaneSlot = LoomSplitSlot(LoomHostView(frame: CGRect(x: 0, y: 0, width: width, height: 300))) }
        func splitPaneSetSlot(leading: CGFloat, trailing: CGFloat) { slot = (leading, trailing) }
        func splitPaneDidAppear(_ animated: Bool) { events.append("shown") }
        func splitPaneDidDisappear(_ animated: Bool) { events.append("hidden") }
    }

    private final class Columns: LoomSplitDelegate {
        let window: LoomViewWindow, split: LoomSplit, list = Pane(), chat = Pane()
        var width: CGFloat = 300

        init(width total: CGFloat) {
            window = LoomViewWindow(size: CGSize(width: total, height: 300))
            split = LoomSplit(frame: window.root.bounds)
            split.collapseToSingle = true
            split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
            split.delegate = self
            window.root.addSubview(split.view)
            split.layout()
        }

        func splitViewDidNeedSwapToLayout(state: LoomSplitState) {
            split.mustMinimisize = state == .minimisize
            let size = state == .minimisize ? 90 : width
            if state == .single {
                if split.contains(pane: list) { split.remove(pane: list) }
            } else if split.contains(pane: list) {
                split.updateStartSize(size: CGSize(width: size, height: size), pane: list)
            } else {
                split.insert(pane: list, proportion: LoomSplitProportion(min: size, max: size), at: 0)
            }
            if !split.contains(pane: chat) { split.insert(pane: chat, proportion: LoomSplitProportion(min: 380, max: .greatestFiniteMagnitude), at: state == .single ? 0 : 1) }
        }

        func splitViewIsCanMinimisize() -> Bool { true }

        func splitViewShouldResize(at point: CGPoint) {
            guard split.state == .dual else { return }
            width = min(max(point.x, 300), split.bounds.width - 380)
            split.updateStartSize(size: CGSize(width: width, height: width), pane: list)
        }

        func drag(by distance: CGFloat) {
            split.view.onEmit?("drag", [.bool(false), .bool(true), .double(5), .double(100), .double(0), .double(0)])
            split.view.onEmit?("drag", [.bool(false), .bool(false), .double(5), .double(100), .double(Double(distance)), .double(0)])
            split.view.onEmit?("release", [])
            split.layout()
        }
    }

    private func frame(_ pane: Pane) -> CGRect { pane.splitPaneView.frame }

    func testAWideWindowShowsTheListBesideTheChatAndANarrowOneOnlyTheChat() {
        let columns = Columns(width: 1000)
        XCTAssertEqual(columns.split.state, .dual)
        XCTAssertTrue(columns.list.splitPaneView.superview === columns.split.view && columns.chat.splitPaneView.superview === columns.split.view)
        XCTAssertEqual(frame(columns.list), CGRect(x: 0, y: 0, width: 300, height: 300))
        XCTAssertEqual(columns.chat.slot.0, 300)
        XCTAssertTrue(LoomSplit.owning(columns.list) === columns.split)
        columns.split.setFrameSize(CGSize(width: 500, height: 300))
        XCTAssertEqual(columns.split.state, .single)
        XCTAssertNil(columns.list.splitPaneView.superview)
        XCTAssertEqual(columns.list.events, ["shown", "hidden"])
        columns.split.layoutSubtreeIfNeeded()
        XCTAssertEqual(columns.chat.slot.0, 0)
        XCTAssertEqual(frame(columns.chat).width, 500)
    }

    func testANewSizeLaysThePanesOutOnce() {
        let columns = Columns(width: 1000)
        for width in [1100, 1200] {
            columns.chat.layouts = 0
            columns.split.setFrameSize(CGSize(width: width, height: 300))
            XCTAssertEqual(columns.chat.layouts, 1)
            XCTAssertEqual(columns.split.bounds.width, CGFloat(width))
            columns.split.layout()
            XCTAssertEqual(columns.chat.layouts, 2, "the next layout is not skipped")
        }
    }

    func testTheListLiesAboveTheChatAlsoWhenItComesBack() throws {
        let columns = Columns(width: 1000), split = columns.split
        func listIsAbove() throws -> Bool {
            split.view.updateNow()
            let views = split.view.subviews
            let list = try XCTUnwrap(views.firstIndex { $0 === columns.list.splitPaneView }), chat = try XCTUnwrap(views.firstIndex { $0 === columns.chat.splitPaneView })
            return list > chat
        }
        XCTAssertTrue(try listIsAbove())
        split.setFrameSize(CGSize(width: 500, height: 300))
        split.setFrameSize(CGSize(width: 1000, height: 300))
        XCTAssertTrue(try listIsAbove())
    }

    func testTheDividerWidensTheListAndFoldsIt() {
        let columns = Columns(width: 1000)
        columns.drag(by: 80)
        XCTAssertEqual(frame(columns.list).width, 380)
        XCTAssertEqual(columns.chat.slot.0, 380)
        columns.drag(by: -350)
        XCTAssertEqual(columns.split.state, .minimisize)
        XCTAssertEqual(frame(columns.list).width, 90)
        columns.drag(by: 250)
        XCTAssertEqual(columns.split.state, .dual)
    }

    func testOnlyTheDividerShowsAResizePointer() {
        let split = Columns(width: 1000).split
        XCTAssertTrue(split.isHandleActive && split.inHandle(CGPoint(x: 300, y: 100)))
        XCTAssertFalse(split.inHandle(CGPoint(x: 500, y: 100)))
    }

    func testTheSideOfTheListFollowsTheReadingDirection() {
        let columns = Columns(width: 1000)
        columns.split.userInterfaceLayoutDirection = .rightToLeft
        columns.split.layout()
        XCTAssertEqual(frame(columns.list).minX, 700)
        XCTAssertEqual(columns.chat.slot.0, 0)
        XCTAssertEqual(columns.chat.slot.1, 300)
    }

    func testASidePanelTakesItsPlaceAndLeavesIt() {
        let columns = Columns(width: 1400), info = Pane()
        columns.split.setTrailing(pane: info, width: 320, minimumLeadingWidth: 380)
        columns.split.layout()
        XCTAssertEqual(columns.chat.slot.1, 320)
        XCTAssertEqual(info.splitPaneView.superview?.frame, CGRect(x: 1080, y: 0, width: 320, height: 300))
        columns.split.setTrailing(pane: nil, width: 320, minimumLeadingWidth: 380)
        columns.split.layout()
        XCTAssertEqual(columns.chat.slot.1, 0)
        XCTAssertNil(info.splitPaneView.superview)
        XCTAssertEqual(info.events, ["shown", "hidden"])
    }
}
#endif
