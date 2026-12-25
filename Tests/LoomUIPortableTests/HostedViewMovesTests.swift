import Foundation
import LoomCore
import XCTest
@testable import LoomUI

final class HostedViewMovesTests: XCTestCase {
    private let spring = LoomCurve(kind: .timing("easeIn"), duration: 0.4, delay: 0.1)
    private let transition = LoomCurve(kind: .timing("linear"), duration: 0.3, delay: 0)

    private func move(moved: Bool = true, created: Bool = false, takesCurve: Bool = false, holdsStill: Bool = false, animation: Double = 0,
                      flush: LoomCurve? = nil, transition: LoomCurve? = nil) -> LoomHostedMove {
        LoomHostedMove.next(moved: moved, created: created, takesCurve: takesCurve, holdsStill: holdsStill, animation: animation,
                            flushCurve: flush, transitionCurve: transition, transitionDuration: transition?.duration)
    }

    func testAViewThatComesBackGoesBelowTheRaisedView() {
        XCTAssertNil(LoomHostedPlace.screen.returnToScreen(hasRaisedView: true))
        XCTAssertEqual(LoomHostedPlace.presentation.returnToScreen(hasRaisedView: true), .onTop)
        for place in [LoomHostedPlace.scrolledDocument, .raised] {
            XCTAssertEqual(place.returnToScreen(hasRaisedView: true), .belowRaisedView)
            XCTAssertEqual(place.returnToScreen(hasRaisedView: false), .onTop)
        }
    }

    func testAnUnchangedPlaceNeedsNoUpdate() {
        let place = CGRect(x: 1, y: 2, width: 30, height: 40)
        let settled = LoomHostedRefresh(isStale: false, resizeOnly: false)
        XCTAssertTrue(settled.measuresPlace)
        XCTAssertFalse(settled.updates(place: place, last: place))
        XCTAssertTrue(settled.updates(place: place.offsetBy(dx: 1, dy: 0), last: place))
        XCTAssertTrue(settled.updates(place: place, last: nil))
        XCTAssertTrue(settled.updates(place: nil, last: place))
    }

    func testALiveResizeUpdatesOnlyWhatIsStale() {
        let place = CGRect(x: 0, y: 0, width: 10, height: 10)
        let resizing = LoomHostedRefresh(isStale: false, resizeOnly: true)
        XCTAssertFalse(resizing.measuresPlace)
        XCTAssertFalse(resizing.updates(place: nil, last: place))
        let stale = LoomHostedRefresh(isStale: true, resizeOnly: true)
        XCTAssertTrue(stale.measuresPlace)
        XCTAssertTrue(stale.updates(place: place, last: place))
    }

    func testOnlyANewViewOnACommittedScreenPlaysItsEntrance() {
        func plays(created: Bool = true, committed: Bool = true, suppressed: Bool = false, quiet: Bool = false, still: Bool = false,
                   adopted: Bool = false, shown: Bool = true, live: Bool = false, shared: Bool = false) -> Bool {
            LoomHostedEntrance(isCommitted: committed, isSuppressed: suppressed, isQuiet: quiet, holdsStill: still)
                .plays(created: created, wasAdopted: adopted, isShown: shown, wasLive: live, isShared: shared)
        }
        XCTAssertTrue(plays())
        XCTAssertFalse(plays(created: false))
        XCTAssertFalse(plays(committed: false))
        XCTAssertFalse(plays(suppressed: true))
        XCTAssertFalse(plays(quiet: true))
        XCTAssertFalse(plays(still: true))
        XCTAssertFalse(plays(adopted: true))
        XCTAssertFalse(plays(shown: false))
        XCTAssertFalse(plays(live: true))
        XCTAssertFalse(plays(shared: true))
    }

    func testOnlyAShownViewOnACommittedScreenPlaysItsExit() {
        func leaves(committed: Bool = true, suppressed: Bool = false, quiet: Bool = false, still: Bool = false, shown: Bool = true) -> Bool {
            LoomHostedEntrance(isCommitted: committed, isSuppressed: suppressed, isQuiet: quiet, holdsStill: still).leaves(isShown: shown)
        }
        XCTAssertTrue(leaves())
        XCTAssertTrue(leaves(suppressed: true))
        XCTAssertFalse(leaves(committed: false))
        XCTAssertFalse(leaves(quiet: true))
        XCTAssertFalse(leaves(still: true))
        XCTAssertFalse(leaves(shown: false))
    }

    func testAKeptViewDoesNotAskWhetherItEnters() {
        var questions = 0
        func ask() -> Bool {
            questions += 1
            return false
        }
        let entrance = LoomHostedEntrance(isCommitted: true, isSuppressed: false, isQuiet: false, holdsStill: false)
        XCTAssertFalse(entrance.plays(created: false, wasAdopted: ask(), isShown: ask(), wasLive: ask(), isShared: ask()))
        XCTAssertEqual(questions, 0)
    }

    func testAViewThatDidNotMoveStays() {
        XCTAssertEqual(move(moved: false, takesCurve: true, animation: 0.2, flush: spring, transition: transition), .stay)
        XCTAssertNil(LoomHostedMove.stay.followPause)
    }

    func testAViewWithItsOwnMotionGetsTheCurve() {
        XCTAssertEqual(move(takesCurve: true, animation: 0.2, flush: spring, transition: transition), .follow(spring))
        XCTAssertEqual(move(takesCurve: true, animation: 0.2, transition: transition), .follow(LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0)))
        XCTAssertEqual(move(takesCurve: true, flush: spring, transition: transition), .follow(transition))
        XCTAssertEqual(move(takesCurve: true), .follow(nil))
        XCTAssertEqual(move(created: true, takesCurve: true, animation: 0.2, flush: spring, transition: transition), .follow(nil))
        XCTAssertEqual(move(takesCurve: true, holdsStill: true, animation: 0.2, flush: spring, transition: transition), .follow(nil))
    }

    func testOtherViewsFollowTheFlushThenTheTransition() {
        XCTAssertEqual(move(animation: 0.2, flush: spring, transition: transition), .follow(spring))
        XCTAssertEqual(move(animation: 0.2, transition: transition), .ease(0.2))
        XCTAssertEqual(move(flush: spring, transition: transition), .transition(0.3))
        XCTAssertEqual(move(flush: spring), .place)
        XCTAssertEqual(move(created: true, animation: 0.2, flush: spring, transition: transition), .place)
    }

    func testFollowingPausesForTheWholeMove() {
        XCTAssertEqual(LoomHostedMove.follow(spring).followPause, 0.5)
        XCTAssertNil(LoomHostedMove.follow(nil).followPause)
        XCTAssertEqual(LoomHostedMove.transition(0.3).followPause, 0.3)
        XCTAssertEqual(LoomHostedMove.ease(0.2).followPause, 0.2)
        XCTAssertNil(LoomHostedMove.place.followPause)
    }

    func testAnUntrustedDocumentIsLimitedInItsHostedViews() {
        let limit = LoomRuntimeLimits.nativeViews
        XCTAssertTrue(LoomHostedField.admits(replacing: false, trusted: false, count: limit - 1))
        XCTAssertFalse(LoomHostedField.admits(replacing: false, trusted: false, count: limit))
        XCTAssertTrue(LoomHostedField.admits(replacing: true, trusted: false, count: limit))
        XCTAssertTrue(LoomHostedField.admits(replacing: false, trusted: true, count: limit))
    }

    func testATextFieldIsCentredAndKeepsItsHeight() {
        XCTAssertEqual(LoomHostedField.height(current: 17, updated: false, natural: 21.2), 17)
        XCTAssertEqual(LoomHostedField.height(current: 17, updated: true, natural: 21.2), 22)
        XCTAssertEqual(LoomHostedField.height(current: 0, updated: false, natural: 21), 21)
        XCTAssertEqual(LoomHostedField.frame(in: CGRect(x: 10, y: 20, width: 100, height: 40), height: 22, inset: 8), CGRect(x: 18, y: 29, width: 84, height: 22))
        XCTAssertEqual(LoomHostedField.frame(in: CGRect(x: 0, y: 0, width: 10, height: 20), height: 20, inset: 8).width, 0)
    }
}
