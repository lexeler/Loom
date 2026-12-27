import LoomCoreAnimation
import XCTest

final class AnimationTimelineOwnershipTests: XCTestCase {
    private let linear = LoomAnimationTiming(kind: .timing("linear"), duration: 1, delay: 0)

    func testALayerDroppedWithoutRemoveIsFreedAndItsPlaceIsUsedAgain() {
        let timeline = LoomAnimationTimeline()
        weak var first: LoomAnimationLayer?
        do {
            let layer = timeline.makeLayer()
            first = layer
            XCTAssertTrue(layer.isAttached)
        }
        XCTAssertNil(first)
        XCTAssertEqual(timeline.placesMade, 0)
        for step in 0 ..< 100 {
            let layer = timeline.makeLayer()
            timeline.commit(at: Double(step)) { $0.set(layer, .opacity, to: 0.5) }
        }
        XCTAssertEqual(timeline.placesMade, 1)
    }

    func testLayersThatNeverChangeAreMadeAndDroppedOnAnyThread() {
        let timeline = LoomAnimationTimeline()
        let moving = timeline.makeLayer()
        timeline.commit(at: 0) { $0.set(moving, .positionX, to: 10, timing: linear) }
        DispatchQueue.concurrentPerform(iterations: 2000) { step in
            let layer = timeline.makeLayer(.init(opacity: 0.25))
            if step % 2 == 0 { timeline.remove(layer) }
        }
        timeline.advance(to: 0.5)
        XCTAssertEqual(moving.presentation.positionX, 5)
        XCTAssertEqual(timeline.placesMade, 1)
    }

    func testALayerStartsFromTheStateItWasMadeWith() {
        let timeline = LoomAnimationTimeline()
        let layer = timeline.makeLayer(.init(positionX: 20, positionY: 3, opacity: 0.5))
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 40, timing: linear) }
        timeline.advance(to: 0.5)
        XCTAssertEqual(layer.presentation, LoomLayerState(positionX: 30, positionY: 3, opacity: 0.5))
    }

    func testALayerWithARunningAnimationLivesUntilItEnds() {
        let timeline = LoomAnimationTimeline()
        var finished: [Bool] = []
        weak var kept: LoomAnimationLayer?
        do {
            let layer = timeline.makeLayer()
            kept = layer
            timeline.commit(at: 0) { $0.set(layer, .positionX, to: 10, timing: linear) { finished.append($0) } }
        }
        XCTAssertNotNil(kept)
        timeline.advance(to: 0.5)
        XCTAssertNotNil(kept)
        XCTAssertEqual(kept?.presentation.positionX, 5)
        timeline.advance(to: 2)
        XCTAssertEqual(finished, [true])
        XCTAssertNil(kept)
        _ = timeline.makeLayer()
        XCTAssertEqual(timeline.placesMade, 1)
    }

    func testTheTimelineMayGoBeforeItsLayers() {
        var timeline: LoomAnimationTimeline? = LoomAnimationTimeline()
        var layer = timeline?.makeLayer()
        timeline?.commit(at: 0) { $0.set(layer!, .opacity, to: 0.5) }
        timeline = nil
        XCTAssertEqual(layer?.model.opacity, 0.5)
        XCTAssertEqual(layer?.isAttached, false)
        layer = nil
        XCTAssertNil(layer)
    }

    func testCompletionsOfOneFrameRunInTheOrderTheirChangesWereMade() {
        let timeline = LoomAnimationTimeline()
        let layers = (0 ..< 3).map { _ in timeline.makeLayer() }
        var order: [Int] = []
        timeline.commit(at: 0) { transaction in
            for (index, layer) in layers.enumerated() {
                transaction.set(layer, .positionX, to: 10, timing: linear) { _ in order.append(index) }
            }
        }
        timeline.advance(to: 2)
        XCTAssertEqual(order, [0, 1, 2])
    }

    func testATimelineMadeOnAnotherThreadRunsWhereItIsFirstUsed() {
        var made: LoomAnimationTimeline?
        let ready = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            made = LoomAnimationTimeline()
            _ = made?.makeLayer()
            ready.signal()
        }
        ready.wait()
        guard let timeline = made else { return XCTFail("no timeline") }
        let layer = timeline.makeLayer()
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 10, timing: linear) }
        timeline.advance(to: 0.5)
        XCTAssertEqual(layer.presentation.positionX, 5)
    }
}
