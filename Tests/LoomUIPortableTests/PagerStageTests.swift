import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class PagerStageTests: XCTestCase {
    private final class Stage: PagerStage {
        let paging = LoomViewPaging()
        private final class Measurer: TextMeasurer {
            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
            func imageSize(_ element: Element) -> CGSize { .zero }
        }

        let runtime: LoomRuntime
        let engine = LayoutEngine(measurer: Measurer())
        var size = CGSize(width: 200, height: 100)
        var held: [Element] = []
        var log: [String] = []
        var whileLayingOut: () -> Void = {}
        var whileScrolling: () -> Void = {}

        init(_ source: String, rightToLeft: Bool = false) throws {
            runtime = LoomRuntime(document: try LoomCompiler.compile(source))
            engine.rightToLeft = rightToLeft
            layOut()
            for page in pager.layoutChildren { page.rendered = pager.pageAttached(page) }
        }

        var pager: Element { runtime.root }
        var pages: [Element] { pager.layoutChildren }

        func layOut() {
            _ = runtime.flush()
            engine.layout(runtime.root, in: size)
        }

        func holdsLayout(in page: Element) -> Bool { held.contains { $0 === page } }

        func layOutHeldChanges() {
            log.append("layout")
            held = []
            whileLayingOut()
            layOut()
        }

        func applyScroll(_ pager: Element) {
            log.append("scroll \(Int(pager.scrollOffset.x))")
            for page in pages { page.rendered = pager.pageAttached(page) }
            whileScrolling()
        }

        func firePage(_ pager: Element, position: CGFloat, animated: Bool, flush: Bool) {
            log.append("page \(position)\(animated ? " animated" : "")\(flush ? "" : " later")")
        }

        func takeLog() -> [String] {
            defer { log = [] }
            return log
        }
    }

    private func stage(page: Int = 0, pages: Int = 3, rightToLeft: Bool = false) throws -> Stage {
        try Stage("""
        state page = \(page)
        state count = \(pages)
        Pager(selection: $page) { for i in range(count) key i { Rect() } }
        """, rightToLeft: rightToLeft)
    }

    func testTheFirstStepOnlyAttachesTheNeighbourAndTheNextOnesFollowTheFinger() throws {
        let stage = try stage()
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.takeLog(), ["scroll 0"], "the page appears before anything moves")
        XCTAssertEqual(stage.pager.pagerKeep, 1)
        XCTAssertEqual(stage.pager.pagerOffset, -30)
        XCTAssertEqual(stage.pages.map(\.rendered), [true, true, false])
        stage.trackPager(stage.pager, -20)
        XCTAssertEqual(stage.takeLog(), ["scroll 50", "page 0.25"])
        stage.trackPager(stage.pager, 10)
        XCTAssertEqual(stage.takeLog(), ["scroll 40", "page 0.2"])
    }

    func testRightToLeftPagesScrollTheOtherWayToTheSamePosition() throws {
        let stage = try stage(rightToLeft: true)
        XCTAssertEqual(stage.pager.scrollOffset.x, 400)
        stage.trackPager(stage.pager, -30)
        stage.trackPager(stage.pager, -20)
        XCTAssertEqual(stage.takeLog(), ["scroll 400", "scroll 350", "page 0.25"])
    }

    func testAChangedNeighbourIsLaidOutBeforeItMoves() throws {
        let stage = try stage()
        stage.held = [stage.pages[1]]
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.takeLog(), ["layout", "scroll 0"])
        XCTAssertEqual(stage.pager.pagerOffset, -30)
        stage.trackPager(stage.pager, -20)
        XCTAssertEqual(stage.takeLog(), ["scroll 50", "page 0.25"], "it is laid out once")
    }

    func testANeighbourThatIsAlreadyShownWaitsForItsLayoutWithoutScrolling() throws {
        let stage = try stage()
        stage.pages[1].rendered = true
        stage.held = [stage.pages[1]]
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.takeLog(), ["layout"])
        XCTAssertEqual(stage.pager.pagerOffset, -30)
    }

    func testANeighbourLeftAtAnOldWidthIsMeasuredAgain() throws {
        let stage = try stage()
        stage.engine.visibleResizeOnly = true
        stage.size.width = 160
        stage.layOut()
        XCTAssertTrue(stage.pages[1].resizeDeferred)
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.takeLog(), ["layout", "scroll 0"])
        XCTAssertFalse(stage.pages[1].resizeDeferred)
        XCTAssertEqual(stage.pages[1].frame.width, 160)
    }

    func testASelectionThatChangesDuringTheLayoutDropsTheStep() throws {
        let stage = try stage()
        stage.held = [stage.pages[1]]
        stage.whileLayingOut = { stage.runtime.set("page", .int(1)) }
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.pager.selectedPage, 1)
        XCTAssertEqual(stage.pager.pagerOffset, 0)
    }

    func testPagesThatChangeDuringTheLayoutDropTheStep() throws {
        let stage = try stage()
        stage.held = [stage.pages[1]]
        stage.whileLayingOut = { stage.runtime.set("count", .int(4)) }
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.pager.pageCount, 4)
        XCTAssertEqual(stage.pager.pagerOffset, 0)
    }

    func testThePositionIsTheOneThatIsLeftAfterScrolling() throws {
        let stage = try stage()
        stage.trackPager(stage.pager, -30)
        stage.whileScrolling = { stage.pager.pagerOffset = 0 }
        stage.log = []
        stage.trackPager(stage.pager, -20)
        XCTAssertEqual(stage.takeLog(), ["scroll 50", "page 0.0"])
    }

    func testThereIsNoTravelPastTheFirstAndTheLastPage() throws {
        for (page, delta) in [(0, CGFloat(500)), (2, -500)] {
            let stage = try stage(page: page)
            stage.trackPager(stage.pager, delta)
            XCTAssertEqual(stage.pager.pagerOffset, 0)
            XCTAssertEqual(stage.pager.pagerKeep, -1)
            XCTAssertEqual(stage.takeLog(), ["scroll \(page * 200)", "page \(CGFloat(page))"])
        }
    }

    func testTurningBackAcrossTheSelectedPageAttachesTheOtherNeighbour() throws {
        let stage = try stage(page: 1)
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.pager.pagerKeep, 2)
        stage.trackPager(stage.pager, 50)
        XCTAssertEqual(stage.pager.pagerKeep, 0)
        XCTAssertEqual(stage.pages.map(\.rendered), [true, true, false])
        XCTAssertEqual(stage.takeLog(), ["scroll 200", "scroll 200"])
        stage.trackPager(stage.pager, 0)
        XCTAssertEqual(stage.takeLog(), ["scroll 180", "page 0.9"])
    }

    func testAPagerWithoutWidthDoesNotMove() throws {
        let stage = try stage()
        stage.size = .zero
        stage.layOut()
        stage.trackPager(stage.pager, -30)
        XCTAssertEqual(stage.takeLog(), [])
        XCTAssertEqual(stage.pager.pagerKeep, -1)
    }

    func testACaughtPageGoesOnFromWhereItIsShown() throws {
        for (rightToLeft, x, next) in [(false, CGFloat(260), 270), (true, 140, 130)] {
            let stage = try stage(page: 1, rightToLeft: rightToLeft)
            stage.pager.pagerKeep = 2
            stage.catchPager(stage.pager, at: x)
            XCTAssertEqual(stage.pager.pagerOffset, -60)
            stage.trackPager(stage.pager, -10)
            XCTAssertEqual(stage.takeLog(), ["scroll \(Int(x))", "scroll \(next)", "page 1.35"])
        }
    }

    func testTheNeighbourLeavesOnceWhenThePageSettles() throws {
        let stage = try stage()
        stage.trackPager(stage.pager, -30)
        stage.log = []
        stage.runtime.root.children.forEach { $0.touched = false }
        stage.releasePages(of: stage.pager)
        XCTAssertEqual(stage.pages.map(\.rendered), [true, false, false])
        XCTAssertTrue(stage.pager.children.allSatisfy(\.touched), "the loop around the pages is drawn again")
        stage.releasePages(of: stage.pager)
        XCTAssertEqual(stage.takeLog().count, 1)
    }

    func testAnEndedSwipeRestsOnTheSelectedPage() throws {
        for (rightToLeft, rest) in [(false, 200), (true, 200)] {
            let stage = try stage(page: 1, rightToLeft: rightToLeft)
            XCTAssertFalse(stage.pager.isTurningPages)
            stage.trackPager(stage.pager, -30)
            stage.trackPager(stage.pager, -30)
            stage.pager.revealAnimationFrom = 10
            XCTAssertTrue(stage.pager.isTurningPages)
            stage.log = []
            stage.restPager(stage.pager)
            XCTAssertFalse(stage.pager.isTurningPages)
            XCTAssertTrue(stage.pager.revealAnimationFrom.isNaN)
            XCTAssertEqual(stage.takeLog(), ["scroll \(rest)", "page 1.0"])
        }
    }

    func testAKeptPageAloneStillCountsAsTurning() throws {
        let stage = try stage()
        stage.trackPager(stage.pager, -30)
        stage.trackPager(stage.pager, 30)
        XCTAssertEqual(stage.pager.pagerOffset, 0)
        XCTAssertTrue(stage.pager.isTurningPages)
    }

    func testAPagerHoldsTheSwipeBackOnlyWhenItIsShownAndPastItsFirstPage() throws {
        func holds(page: Int, _ modifiers: String = "", outer: String = "", rendered: Bool = true) throws -> Bool {
            let runtime = LoomRuntime(document: try LoomCompiler.compile("""
            state page = \(page)
            VStack { VStack { Pager(selection: $page) { Rect(); Rect() }\(modifiers) }\(outer) }
            """))
            func pager(in e: Element) -> Element? { e.isPager ? e : e.children.lazy.compactMap(pager).first }
            try XCTUnwrap(pager(in: runtime.root)).rendered = rendered
            return runtime.root.holdsTurnedPager
        }
        XCTAssertTrue(try holds(page: 1))
        XCTAssertFalse(try holds(page: 0))
        XCTAssertFalse(try holds(page: 1, rendered: false))
        XCTAssertFalse(try holds(page: 1, ".disabled(true)"))
        XCTAssertFalse(try holds(page: 1, ".hidden(true)"))
        XCTAssertFalse(try holds(page: 1, outer: ".hidden(true)"))
    }

    func testAPagerInsideOneThatIsNotShownStillHoldsTheSwipeBack() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        Pager(selection: 1) { Rect(); Pager(selection: 1) { Rect(); Rect() } }
        """))
        let inner = try XCTUnwrap(runtime.root.children.first { $0.isPager })
        inner.rendered = true
        XCTAssertFalse(runtime.root.rendered)
        XCTAssertTrue(runtime.root.holdsTurnedPager)
    }
}

final class HorizontalSwipeOwnerTests: XCTestCase {
    private func elements() throws -> (strip: Element, short: Element, pager: Element, row: Element, plain: Element) {
        final class Measurer: TextMeasurer {
            func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
            func imageSize(_ element: Element) -> CGSize { .zero }
        }
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        VStack(spacing: 0) {
            ScrollView(.horizontal) { Rect().frame(width: 300, height: 20) }.fillWidth()
            ScrollView(.horizontal) { Rect().frame(width: 100, height: 20) }.fillWidth()
            Pager(selection: 0) { Rect(); Rect() }.fillWidth().frame(height: 20)
            VStack { Rect().frame(height: 20) }.fillWidth().reveal(trailing: [["id": "pin", "title": "Pin"]]) { }
            Rect().frame(height: 20)
        }.fillWidth()
        """))
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 200, height: 200))
        let views = runtime.root.layoutChildren
        return (views[0], views[1], views[2], views[3], views[4])
    }

    private func owned(_ element: Element, at x: CGFloat = 100, revealIsOpen: Bool = false, titles: ((Element) -> Bool)? = nil, zone: CGFloat = 20) -> Bool {
        holdsHorizontalSwipe(revealIsOpen: revealIsOpen, scrollsTitles: titles, edgeZone: { min(zone, $0 / 2) }) { $0(element) ? (element, CGPoint(x: x, y: 5)) : nil }
    }

    func testAStripKeepsTheSwipeOnlyWhileItsContentOverflows() throws {
        let views = try elements()
        XCTAssertTrue(owned(views.strip))
        XCTAssertFalse(owned(views.short))
        XCTAssertGreaterThan(views.pager.contentSize.width, views.pager.frame.width)
        XCTAssertFalse(owned(views.pager), "a pager asks for its pages itself")
        XCTAssertFalse(owned(views.plain))
    }

    func testARowKeepsTheSwipeNearEitherEdge() throws {
        let row = try elements().row
        XCTAssertEqual(row.frame.width, 200)
        XCTAssertEqual([0, 20, 20.5, 100, 179.5, 180, 200].map { owned(row, at: $0) }, [true, true, false, false, false, true, true])
        XCTAssertFalse(owned(row, at: 5, zone: 0))
        XCTAssertTrue(owned(row, at: 100, zone: 500), "a zone of half the row covers all of it")
    }

    func testAnOpenRowKeepsEverySwipe() throws {
        XCTAssertTrue(owned(try elements().plain, revealIsOpen: true))
    }

    func testTitlesThatScrollKeepTheSwipe() throws {
        let plain = try elements().plain
        XCTAssertTrue(owned(plain, titles: { $0 === plain }))
        XCTAssertFalse(owned(plain, titles: { _ in false }))
    }
}
