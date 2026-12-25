@testable import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class TabGroupPillTests: XCTestCase {
    private final class Item {}

    private let layout = LoomTabGroupLayout(size: CGSize(width: 408, height: 48), count: 4, scale: 2)
    private let items = (0 ..< 4).map { _ in Item() }
    private var keys: [ObjectIdentifier] { items.map(ObjectIdentifier.init) }

    private func state(selected: Int = 0, reorder: Bool = false, elastic: Bool = false) -> LoomTabGroupState {
        var state = LoomTabGroupState(elastic: elastic)
        state.apply(LoomTabGroupState.Settings(.record(["selected": .int(selected), "reorder": .bool(reorder)])),
                    LoomTabGroupState.Contents(size: CGSize(width: 408, height: 48), keys: keys, ids: ["a", "b", "c", "d"]))
        return state
    }

    private func press(_ state: inout LoomTabGroupState, _ index: Int, dragTo x: CGFloat? = nil) {
        let center = layout.itemFrames[index].midX
        state.press(index, at: CGPoint(x: center, y: 20), center: center, resting: center, timestamp: 10, in: layout)
        if let x { _ = state.drag(to: CGPoint(x: x, y: 20), timestamp: 11, in: layout) }
    }

    private func pill(_ state: LoomTabGroupState, lens: Bool = false, still: Bool = false, origin: CGPoint = .zero, press: LoomGlassStretch? = nil) -> TabGroupPill {
        state.pill(in: layout, nativeLens: lens, reduceMotion: still, origin: origin, press: press) { (self.layout.itemFrames[$0], 30) }
    }

    func testARestingPillLiesUnderTheSelection() {
        let resting = pill(state(selected: 2), origin: CGPoint(x: 4, y: 1))
        XCTAssertEqual(resting, TabGroupPill(frame: layout.itemFrames[2].offsetBy(dx: -4, dy: -1), isLifted: false, lens: 0, pill: 1, plate: 0))
        XCTAssertEqual(pill(state(selected: 2), lens: true), TabGroupPill(frame: layout.itemFrames[2], isLifted: false, lens: 1, pill: 0, plate: 0))
    }

    func testAPressLiftsThePillUnlessMotionIsReduced() {
        var pressed = state()
        press(&pressed, 1)
        XCTAssertEqual(pill(pressed), TabGroupPill(frame: layout.itemFrames[1].insetBy(dx: -8, dy: -8), isLifted: true, lens: 0, pill: 1, plate: 1))
        XCTAssertEqual(pill(pressed, lens: true), TabGroupPill(frame: layout.itemFrames[1].insetBy(dx: -10, dy: -8), isLifted: true, lens: 1, pill: 0, plate: 0))
        XCTAssertEqual(pill(pressed, still: true), TabGroupPill(frame: layout.itemFrames[1], isLifted: false, lens: 0, pill: 1, plate: 0))
    }

    func testOnlyAnElasticPillFollowsTheStretch() {
        let stretch = LoomGlassStretch(scaleX: 2, scaleY: 1, tx: 12, ty: 3)
        for elastic in [false, true] {
            var pressed = state(elastic: elastic)
            XCTAssertNil(pressed.barStretch(to: .zero))
            press(&pressed, 1)
            let lifted = layout.itemFrames[1].insetBy(dx: -8, dy: -8)
            XCTAssertEqual(pill(pressed, press: stretch).frame, elastic ? lifted.offsetBy(dx: 2, dy: 1) : lifted)
            XCTAssertEqual(pill(pressed, still: true, press: stretch).frame, layout.itemFrames[1])
            let pulled = LoomGlassTouchPlan.stretch(size: CGSize(width: 408, height: 48), tracking: true, delta: CGPoint(x: 5, y: -2))
            XCTAssertEqual(pressed.barStretch(to: CGPoint(x: layout.itemFrames[1].midX + 5, y: 18)), elastic ? pulled : nil)
        }
    }

    func testAGlassLensFollowsTheFingerInsteadOfTheStretch() {
        let stretch = LoomGlassStretch(scaleX: 2, scaleY: 1, tx: 12, ty: 3), lifted = layout.itemFrames[3].insetBy(dx: -8, dy: -8)
        for (elastic, offset) in [(true, 4.0), (false, 0)] {
            var pressed = state(elastic: elastic)
            pressed.hasGlassLens = true
            press(&pressed, 3, dragTo: 500)
            XCTAssertEqual(pill(pressed, lens: true, press: stretch).frame, lifted.offsetBy(dx: offset, dy: 0))
        }
    }

    func testABarUnderAGlassLensFollowsTheFingerInWholePointsOnceItIsLifted() {
        let center = layout.itemFrames[1].midX, touch = CGPoint(x: center + 4.6, y: 18.4)
        for (elastic, glass) in [(true, true), (true, false), (false, true)] {
            var pressed = state(elastic: elastic)
            pressed.hasGlassLens = glass
            XCTAssertEqual(pressed.followed(touch), touch)
            press(&pressed, 1)
            XCTAssertEqual(pressed.followed(touch), elastic && glass ? CGPoint(x: center + 5, y: 18.4) : touch)
            XCTAssertEqual([10, 10.44, 10.46].map(pressed.barFollows), glass ? [false, false, true] : [true, true, true])
            let stretched = LoomGlassTouchPlan.barStretch(size: CGSize(width: 408, height: 48), start: CGPoint(x: center, y: 20), point: touch)
            if glass { XCTAssertEqual(pressed.barStretch(to: touch), elastic ? stretched : nil) }
            XCTAssertEqual([pressed.barLift, pressed.barDrop].map(\.stiffness), glass ? [411, 311.5] : [568, 460])
            XCTAssertEqual(pressed.barPull?.stiffness, glass ? 411 : nil)
        }
        var idle = state(elastic: true)
        idle.hasGlassLens = true
        XCTAssertFalse(idle.barFollows(at: 20))
        XCTAssertNil(idle.barStretch(to: touch))
    }

    func testABarWhoseTabsCanBeMovedStretchesOnlyUnderAGlassLensAndUntilATabIsPickedUp() {
        for glass in [false, true] {
            var held = state(reorder: true, elastic: true)
            held.hasGlassLens = glass
            press(&held, 0)
            XCTAssertEqual(held.stretches, glass)
            _ = held.drag(to: CGPoint(x: 200, y: 20), timestamp: 11, in: layout)
            XCTAssertNotNil(held.reorderGesture)
            XCTAssertFalse(held.stretches)
        }
    }

    func testTheMarkerSpringsToTheChoiceAndDroppedTabsEaseIntoPlace() {
        XCTAssertEqual([true, false].map(LoomSegmentsTransition.selectingTab), [.spring(0.4), .immediate])
        XCTAssertEqual([false, true].map(LoomSegmentsTransition.settlingTabs), [.easeOut(0.22), .immediate])
    }

    func testAReorderHidesThePillAndMovesItWithTheSelectedItem() {
        var dragged = state(selected: 1, reorder: true)
        press(&dragged, 0, dragTo: 200)
        XCTAssertNotNil(dragged.reorderGesture)
        XCTAssertEqual(pill(dragged), TabGroupPill(frame: layout.itemFrames[1].offsetBy(dx: 30, dy: 0), isLifted: false, lens: 0, pill: 0, plate: 0))
        XCTAssertEqual(pill(dragged, lens: true).lens, 0)
        XCTAssertEqual(pill(dragged, still: true).pill, 1)
        XCTAssertEqual(TabGroupPill.dropped(CGRect(x: 0, y: 0, width: 100, height: 40)), CGRect(x: 10, y: 8, width: 80, height: 24))
    }

    func testAChangeRedrawsOnlyWhatItMoves() {
        let none = LoomTabGroupState.Change(selects: false, rebuilds: false, cancels: false), selects = LoomTabGroupState.Change(selects: true, rebuilds: false, cancels: false)
        let rebuilds = LoomTabGroupState.Change(selects: true, rebuilds: true, cancels: true)
        var state = state(reorder: true)
        func refresh(_ change: LoomTabGroupState.Change, lens: Bool = false, pickedUp: Bool = false, moved: Bool = false) -> TabGroupRefresh {
            state.refresh(after: change, lensChanged: lens, pickedUp: pickedUp) { moved }
        }
        XCTAssertEqual(refresh(none), TabGroupRefresh(placesItems: false, selection: .follows(reordering: false)))
        XCTAssertEqual(refresh(none, moved: true), TabGroupRefresh(placesItems: true, selection: .follows(reordering: false)))
        XCTAssertEqual(refresh(selects), TabGroupRefresh(placesItems: false, selection: .slides))
        XCTAssertEqual(refresh(rebuilds), TabGroupRefresh(placesItems: true, selection: .jumps))
        XCTAssertEqual(refresh(none, lens: true), TabGroupRefresh(placesItems: true, selection: .jumps))
        XCTAssertEqual(refresh(none, pickedUp: true, moved: true), TabGroupRefresh(placesItems: false, selection: .follows(reordering: true)))
        press(&state, 0, dragTo: 200)
        XCTAssertEqual(refresh(selects, moved: true), TabGroupRefresh(placesItems: false, selection: .follows(reordering: true)))
    }

    func testPosesKeepOnlyWhatDiffersFromTheLayout() {
        var poses = TabGroupPoses()
        XCTAssertFalse(poses.set(keys[0], offset: 0, scale: nil))
        XCTAssertTrue(poses.set(keys[0], offset: 12, scale: nil))
        XCTAssertTrue(poses.set(keys[0], offset: nil, scale: 1.15))
        XCTAssertFalse(poses.set(keys[0], offset: 12, scale: 1.15))
        XCTAssertEqual(poses[keys[0]], TabGroupPoses.Pose(offset: 12, scale: 1.15))
        XCTAssertEqual(poses[keys[0]].transform, LoomTransform3D.identity.translatedBy(x: 12, y: 0, z: 0).scaledBy(x: 1.15, y: 1.15, z: 1))
        XCTAssertEqual(poses[keys[0]].transform.m41, 12)
        XCTAssertTrue(poses.set(keys[1], offset: 3, scale: nil))
        poses.place([(keys[0], 50), (keys[1], 150)], pixelScale: 2)
        XCTAssertTrue(poses.isPlaced([(keys[0], 50), (keys[1], 150)], pixelScale: 2))
        XCTAssertFalse(poses.isPlaced([(keys[0], 50), (keys[1], 150)], pixelScale: 1))
        XCTAssertFalse(poses.isPlaced([(keys[0], 50), (keys[1], 151)], pixelScale: 2))
        XCTAssertFalse(poses.isPlaced([(keys[2], 50)], pixelScale: 2))
        poses.keep([keys[1]])
        XCTAssertEqual(poses[keys[0]], TabGroupPoses.Pose())
        XCTAssertEqual(poses[keys[1]].offset, 3)
        XCTAssertFalse(poses.isPlaced([(keys[0], 50)], pixelScale: 2))
        poses.reset()
        XCTAssertEqual(poses[keys[1]], TabGroupPoses.Pose())
        XCTAssertTrue(poses.isPlaced([(keys[1], 150)], pixelScale: 2))
    }

    func testAPressPicksTheItemShownUnderThePointer() {
        let shown: [CGFloat] = [154, 54, 254, 354]
        XCTAssertEqual(state().item(at: CGPoint(x: 60, y: 0), in: layout) { shown[$0] }, 0)
        XCTAssertEqual(state(reorder: true).item(at: CGPoint(x: 60, y: 0), in: layout) { shown[$0] }, 1)
        XCTAssertNil(LoomTabGroupState(elastic: false).item(at: .zero, in: layout) { shown[$0] })
    }
}
