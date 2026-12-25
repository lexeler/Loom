@testable import LoomUI
import XCTest

final class ModalSourceHoldTests: XCTestCase {
    private final class Source: ModalHeldSource {
        var isHidden = false
        var heldOpacity: Float?
        let hostsVisualEffect: Bool
        var changes: [Bool] = []
        var changed: () -> Void = {}

        init(effect: Bool = false, opacity: Float? = 0.7) {
            hostsVisualEffect = effect
            heldOpacity = opacity
        }

        func holdDidChange(_ isHeld: Bool) {
            changes.append(isHeld)
            changed()
        }
    }

    func testAPlainSourceTurnsClearAndGetsItsOpacityBack() {
        let source = Source(), hold = ModalSourceHold<Source>()
        hold.hold(source)
        XCTAssertTrue(hold.source === source)
        XCTAssertEqual(source.heldOpacity, 0)
        XCTAssertFalse(source.isHidden)
        hold.release()
        XCTAssertNil(hold.source)
        XCTAssertEqual(source.heldOpacity, 0.7)
        XCTAssertEqual(source.changes, [true, false])
    }

    func testASourceWithAnEffectIsHiddenAndKeepsItsOpacity() {
        for hidden in [false, true] {
            let source = Source(effect: true), hold = ModalSourceHold<Source>()
            source.isHidden = hidden
            hold.hold(source)
            XCTAssertTrue(source.isHidden)
            XCTAssertEqual(source.heldOpacity, 0.7)
            hold.release()
            XCTAssertEqual(source.isHidden, hidden)
        }
    }

    func testTheLastOfSeveralHoldsRestoresTheSource() {
        for (effect, first) in [(false, 0), (false, 1), (true, 0), (true, 1)] {
            let source = Source(effect: effect), holds = [ModalSourceHold<Source>(), ModalSourceHold<Source>()]
            holds.forEach { $0.hold(source) }
            holds[first].release()
            holds[first].release()
            XCTAssertEqual([source.isHidden, source.heldOpacity == 0], [effect, !effect])
            XCTAssertEqual(source.changes, [true])
            holds[1 - first].release()
            XCTAssertFalse(source.isHidden)
            XCTAssertEqual(source.heldOpacity, 0.7)
            XCTAssertEqual(source.changes, [true, false])
        }
    }

    func testHoldingAgainLetsGoOfTheSourceBefore() {
        let first = Source(), second = Source(), hold = ModalSourceHold<Source>()
        [first, first, second].forEach(hold.hold)
        XCTAssertEqual([first.heldOpacity, second.heldOpacity], [0.7, 0])
        hold.release()
        XCTAssertEqual(second.heldOpacity, 0.7)
    }

    func testReleasingTwiceRestoresOnce() {
        let source = Source(), hold = ModalSourceHold<Source>()
        hold.release()
        hold.hold(source)
        hold.release()
        source.heldOpacity = 0.2
        hold.release()
        XCTAssertEqual(source.heldOpacity, 0.2)
        XCTAssertEqual(source.changes, [true, false])
    }

    func testTheSourceIsFreeBeforeItHearsAboutTheRelease() {
        let source = Source(), hold = ModalSourceHold<Source>()
        hold.hold(source)
        var held: Source? = source
        source.changed = { held = hold.source }
        hold.release()
        XCTAssertNil(held)
    }

    func testARemovedSourceIsNotKeptAlive() {
        let hold = ModalSourceHold<Source>()
        weak var removed: Source?
        do {
            let source = Source()
            removed = source
            hold.hold(source)
        }
        XCTAssertNil(removed)
        XCTAssertNil(hold.source)
        hold.release()
    }
}
