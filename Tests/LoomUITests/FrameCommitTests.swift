import AppKit
import LoomCoreAnimation
import XCTest
@testable import LoomUI

final class FrameCommitTests: XCTestCase {
    private func waitForDrain() {
        let deadline = Date().addingTimeInterval(5)
        while LoomFrameCommit.hasPending && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        RunLoop.current.run(mode: .default, before: Date())
    }

    private static func hasOpenTransaction() -> Bool {
        let layer = CALayer(), mark = CABasicAnimation(keyPath: "opacity")
        mark.duration = 1
        CATransaction.begin()
        layer.add(mark, forKey: "mark")
        CATransaction.commit()
        return layer.animation(forKey: "mark")?.beginTime == 0
    }

    static func commitsBetweenFrames(of view: LoomView, frames: Int, step: (Int) -> Void) -> Int {
        let clock = LoomFrameClock(view: view), previous = view.frameClock
        view.frameClock = clock
        clock.drive(period: 1.0 / 120, from: CACurrentMediaTime())
        view.window?.animationBehavior = .none
        view.window?.orderFrontRegardless()
        defer {
            clock.visibilityOverride = false
            view.frameClock = previous
            view.window?.orderOut(nil)
        }
        var fewest = Int.max
        for _ in 0 ..< 3 where fewest > 0 {
            var commits = 0
            let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
            let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 1_999_999) { _, _ in commits += hasOpenTransaction() ? 1 : 0 }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            for frame in 0 ..< frames {
                step(frame)
                clock.advanceManual(to: CACurrentMediaTime())
                view.updateNow()
                CATransaction.flush()
                RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 120))
            }
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            fewest = min(fewest, commits)
        }
        return fewest
    }

    private func retireOneLayer() -> () -> CALayer? {
        weak var held: CALayer?
        autoreleasepool {
            let layer = CALayer()
            held = layer
            LoomFrameCommit.frame { LoomFrameCommit.retire(layer) }
        }
        return { held }
    }

    func testARemovedLayerOutlivesTheCommitOfItsFrame() {
        let clock = LoomFrameClock(view: NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)))
        clock.useManualTime(period: 1 / 120)
        clock.drive(period: 1 / 120, from: 100)
        let batching = clock.add(maxFps: 0, fast: true) { _ in }
        let committing = clock.add(maxFps: 0) { _ in }
        clock.refresh()
        XCTAssertTrue(LoomFrameCommit.defers)
        clock.deliver(100)
        let held = retireOneLayer()
        clock.deliver(100 + 1.0 / 120)
        XCTAssertNotNil(held(), "the layer was removed after the last tick, so its removal is not committed yet")
        clock.deliver(100 + 1.0 / 120)
        XCTAssertNotNil(held(), "a second clock ticked in the same frame")
        clock.deliver(100 + 2.0 / 120)
        XCTAssertNil(held())
        committing()
        batching()
        XCTAssertFalse(LoomFrameCommit.defers)
    }

    func testRemovedLayersWaitForAFrameThatCommitsAnyway() {
        let clock = LoomFrameClock(view: NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)))
        clock.useManualTime(period: 1 / 120)
        clock.drive(period: 1 / 120, from: 100)
        let cancel = clock.add(maxFps: 0, fast: true) { _ in }
        clock.refresh()
        clock.deliver(100)
        let held = retireOneLayer()
        CATransaction.flush()
        for frame in 1 ... 5 {
            clock.deliver(100 + Double(frame) / 120)
            XCTAssertFalse(Self.hasOpenTransaction(), "frame \(frame)")
        }
        XCTAssertNotNil(held())
        clock.deliver(101)
        LoomFrameCommit.transaction = LoomAnimationTransaction(targetTime: 101.1)
        LoomFrameCommit.frame {}
        LoomFrameCommit.transaction = LoomAnimationTransaction(targetTime: 101.2)
        LoomFrameCommit.frame {}
        LoomFrameCommit.transaction = LoomAnimationTransaction()
        XCTAssertNil(held())
        cancel()
    }

    func testRemovedLayersLeaveWhenBatchingEnds() {
        LoomFrameCommit.beginFrames()
        let held = retireOneLayer()
        XCTAssertNotNil(held())
        LoomFrameCommit.endFrames()
        XCTAssertFalse(LoomFrameCommit.hasPending)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(held())
    }

    func testARemovedMaskOutlivesTheCommitOfItsFrame() {
        let owner = LoomLayer()
        weak var mask: CALayer?
        LoomFrameCommit.beginFrames()
        autoreleasepool {
            let layer = CALayer()
            owner.mask = layer
            mask = layer
        }
        CATransaction.flush()
        autoreleasepool { owner.retireMask() }
        CATransaction.flush()
        XCTAssertNil(owner.mask)
        XCTAssertFalse(owner.modelHasMask)
        XCTAssertNotNil(mask)
        LoomFrameCommit.endFrames()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertNil(mask)
    }

    func testAMaskThatMovedToAnotherLayerLeavesNoTrace() {
        let first = LoomLayer(), second = LoomLayer(), mask = CALayer()
        first.mask = mask
        second.mask = mask
        first.retireMask()
        XCTAssertFalse(first.modelHasMask)
        XCTAssertTrue(second.mask === mask)
    }

    func testRemovedLayersLeaveWithoutAClock() {
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        let held = retireOneLayer()
        for _ in 0 ..< 3 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
            LoomFrameCommit.frame {}
        }
        XCTAssertNil(held())
    }

    func testDeliveriesApplyAtOnceWithoutFrames() {
        let layer = CALayer()
        LoomFrameCommit.deliver { layer.opacity = 0.5 }
        XCTAssertEqual(layer.opacity, 0.5)
    }

    func testDeliveriesWaitForTheNextFrameWhileBatching() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver { layer.opacity = 0.5 }
        XCTAssertEqual(layer.opacity, 1)
        var order: [String] = []
        LoomFrameCommit.frame {
            order.append(layer.opacity == 0.5 ? "delivered" : "pending")
        }
        XCTAssertEqual(order, ["delivered"])
        LoomFrameCommit.endFrames()
        XCTAssertFalse(LoomFrameCommit.hasPending)
    }

    func testDeferredWorkRunsBeforeTheStepInOneFrame() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        XCTAssertTrue(LoomFrameCommit.deferWork { order.append("prefetch") })
        LoomFrameCommit.deliver { order.append("delivery") }
        LoomFrameCommit.frame { order.append("step") }
        XCTAssertEqual(order, ["prefetch", "delivery", "step"])
        LoomFrameCommit.endFrames()
    }

    func testTickDrainsOnlyWhenNoStepRanSinceTheLastTick() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.frame {}
        LoomFrameCommit.deliver { layer.opacity = 0.25 }
        LoomFrameCommit.tick(active: false) {}
        XCTAssertEqual(layer.opacity, 1)
        LoomFrameCommit.tick(active: false) {}
        XCTAssertEqual(layer.opacity, 0.25)
        LoomFrameCommit.endFrames()
    }

    func testActiveTickDrainsBeforeItsStep() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.frame {}
        LoomFrameCommit.deliver { layer.opacity = 0.25 }
        var seen: Float = 0
        LoomFrameCommit.tick(active: true) { seen = layer.opacity }
        XCTAssertEqual(seen, 0.25)
        LoomFrameCommit.endFrames()
    }

    func testNestedFramesDrainOnce() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver { order.append("delivery") }
        LoomFrameCommit.frame(bracket: true) {
            order.append("outer")
            LoomFrameCommit.deliver { order.append("late") }
            LoomFrameCommit.frame { order.append("inner") }
        }
        XCTAssertEqual(order, ["delivery", "outer", "inner"])
        LoomFrameCommit.frame {}
        XCTAssertEqual(order, ["delivery", "outer", "inner", "late"])
        LoomFrameCommit.endFrames()
    }

    func testImageDeliveryAfterFramesEndCannotBeOverwrittenByThePendingFrame() {
        let layer = CALayer()
        let preview = FakeImageSource.image("preview")
        let full = FakeImageSource.image("full")
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver {
            order.append("preview")
            layer.contents = preview
        }
        LoomFrameCommit.endFrames()
        LoomFrameCommit.deliver {
            order.append("full")
            layer.contents = full
        }
        XCTAssertNil(layer.contents)
        waitForDrain()
        XCTAssertEqual(order, ["preview", "full"])
        XCTAssertTrue(layer.contents as AnyObject? === full)
        XCTAssertFalse(LoomFrameCommit.hasPending)
    }

    func testPendingWorkDrainsAfterFramesEnd() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver { layer.opacity = 0.75 }
        LoomFrameCommit.endFrames()
        XCTAssertEqual(layer.opacity, 1)
        waitForDrain()
        XCTAssertEqual(layer.opacity, 0.75)
        XCTAssertFalse(LoomFrameCommit.hasPending)
    }

    func testDeferWorkIsRefusedWithoutFrames() {
        XCTAssertFalse(LoomFrameCommit.deferWork {})
    }

    func testFinalImageDoesNotGetOverwrittenByTheLastScrollFrame() {
        let layer = CALayer()
        let thumbnail = FakeImageSource.image("thumb")
        let final = FakeImageSource.image("full")
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.deliver { layer.contents = thumbnail }
        LoomFrameCommit.endFrames()
        LoomFrameCommit.deliver { layer.contents = final }
        XCTAssertNil(layer.contents)
        waitForDrain()
        XCTAssertTrue(layer.contents as AnyObject? === final)
        XCTAssertFalse(LoomFrameCommit.hasPending)
    }

    func testHostWorkRunsAtOnceWithoutFrames() {
        var ran = false
        LoomView.performOnScrollFrame { ran = true }
        XCTAssertTrue(ran)
    }

    func testHostWorkWaitsForTheNextFrameAndRunsBeforeTheStep() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomView.performOnScrollFrame { order.append("host") }
        XCTAssertEqual(order, [])
        LoomFrameCommit.deliver { order.append("delivery") }
        LoomFrameCommit.frame { order.append("step") }
        XCTAssertEqual(order, ["host", "delivery", "step"])
        LoomFrameCommit.endFrames()
    }

    func testHostWorkInsideAFrameRunsAtOnce() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomFrameCommit.frame(bracket: true) {
            LoomView.performOnScrollFrame { order.append("host") }
            order.append("step")
        }
        XCTAssertEqual(order, ["host", "step"])
        LoomFrameCommit.endFrames()
    }

    func testHostWorkKeepsItsOrderAfterFramesEnd() {
        var order: [String] = []
        LoomFrameCommit.beginFrames()
        LoomView.performOnScrollFrame { order.append("first") }
        LoomFrameCommit.endFrames()
        LoomView.performOnScrollFrame { order.append("second") }
        XCTAssertEqual(order, [])
        waitForDrain()
        XCTAssertEqual(order, ["first", "second"])
        LoomView.performOnScrollFrame { order.append("third") }
        XCTAssertEqual(order, ["first", "second", "third"])
    }

    private func visibleClock() -> LoomFrameClock {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = NSView()
        window.contentView = view
        addTeardownBlock { window.contentView = nil }
        let clock = LoomFrameClock(view: view)
        clock.drive(period: 1.0 / 60, from: 1)
        return clock
    }

    func testAReleasedClockTakesItsRequestedFrameWithIt() {
        var ran = false
        autoreleasepool {
            let clock = visibleClock()
            XCTAssertTrue(LoomFrameCommit.deferWork { ran = true })
            XCTAssertTrue(LoomFrameCommit.defers)
            XCTAssertEqual(clock.subscriberCount, 1)
        }
        XCTAssertFalse(LoomFrameCommit.defers)
        waitForDrain()
        XCTAssertTrue(ran)
    }

    func testAClockWithoutAWindowIsNotAskedForAFrame() {
        let clock = LoomFrameClock(view: NSView())
        clock.drive(period: 1.0 / 60, from: 1)
        XCTAssertFalse(LoomFrameCommit.deferWork {})
        XCTAssertEqual(clock.subscriberCount, 0)
    }

    func testWorkWithoutFramesWaitsForOneFrameOfAVisibleClock() {
        let clock = visibleClock()
        let layer = CALayer()
        var order: [String] = []
        LoomFrameCommit.deliver { layer.opacity = 0.5 }
        XCTAssertTrue(LoomFrameCommit.deferWork { order.append("prefetch") })
        XCTAssertTrue(LoomFrameCommit.inNextFrame { order.append("retired") })
        XCTAssertEqual(layer.opacity, 1)
        XCTAssertEqual(order, [])
        XCTAssertEqual(clock.subscriberCount, 1)
        clock.advanceManual(to: 1 + 1.0 / 60)
        XCTAssertEqual(layer.opacity, 0.5)
        XCTAssertEqual(order, ["retired", "prefetch"])
        XCTAssertEqual(clock.subscriberCount, 0)
        XCTAssertFalse(LoomFrameCommit.hasPending)
        XCTAssertFalse(LoomFrameCommit.defers)
    }

    func testWorkRunsAtOnceWhenNoClockIsVisible() {
        let clock = visibleClock()
        clock.visibilityOverride = false
        let layer = CALayer()
        LoomFrameCommit.deliver { layer.opacity = 0.5 }
        XCTAssertEqual(layer.opacity, 0.5)
        XCTAssertFalse(LoomFrameCommit.deferWork {})
        XCTAssertFalse(LoomFrameCommit.inNextFrame {})
        XCTAssertEqual(clock.subscriberCount, 0)
    }

    func testWorkRunsWithoutTheFrameWhenTheClockStalls() {
        let clock = visibleClock()
        var order: [String] = []
        XCTAssertTrue(LoomFrameCommit.inNextFrame { order.append("retired") })
        LoomFrameCommit.deliver { order.append("delivery") }
        XCTAssertEqual(order, [])
        let deadline = Date().addingTimeInterval(2)
        while order.count < 2, Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(order, ["retired", "delivery"])
        XCTAssertEqual(clock.subscriberCount, 0)
        XCTAssertFalse(LoomFrameCommit.defers)
    }

    func testWorkAddedWhileARequestedFrameDrainsRunsInTheNextOne() {
        let clock = visibleClock()
        var order: [String] = []
        XCTAssertTrue(LoomFrameCommit.deferWork {
            order.append("first")
            XCTAssertTrue(LoomFrameCommit.deferWork { order.append("second") })
        })
        clock.advanceManual(to: 1 + 1.0 / 60)
        XCTAssertEqual(order, ["first"])
        clock.advanceManual(to: 1 + 2.0 / 60)
        XCTAssertEqual(order, ["first", "second"])
        XCTAssertEqual(clock.subscriberCount, 0)
        XCTAssertFalse(LoomFrameCommit.defers)
    }

    func testSubscribersOfOneClockShareOneCommitPerFrame() throws {
        typealias Counter = @convention(c) () -> UInt32
        let symbol = try XCTUnwrap(dlsym(dlopen(nil, RTLD_NOW), "CAGetTransactionCounter"))
        let counter = unsafeBitCast(symbol, to: Counter.self)
        let clock = LoomFrameClock(view: NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)))
        let progress = CALayer(), scroll = CALayer()
        let cancelProgress = clock.add(maxFps: 0) { _ in
            CATransaction.begin()
            progress.opacity = progress.opacity == 1 ? 0.5 : 1
            CATransaction.commit()
        }
        let cancelScroll = clock.add(maxFps: 0, fast: true) { _ in
            LoomFrameCommit.frame(bracket: true) { scroll.opacity = scroll.opacity == 1 ? 0.5 : 1 }
        }
        defer {
            cancelProgress()
            cancelScroll()
        }
        CATransaction.flush()
        let before = counter()
        clock.deliver(CACurrentMediaTime())
        XCTAssertEqual(counter() &- before, 0, "the ticks join the commit of the run loop")
        CATransaction.flush()
        XCTAssertEqual(counter() &- before, 1, "a radial tick and a scroll step in the same frame flush once")
        XCTAssertEqual(progress.opacity, 0.5)
        XCTAssertEqual(scroll.opacity, 0.5)
    }

    private func fade(_ layer: CALayer, duration: CFTimeInterval) {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0
        animation.duration = duration
        animation.beginTime = CACurrentMediaTime()
        layer.add(animation, forKey: "fade")
    }

    func testTimingTracksFollowTheSpeedOfTheLayer() throws {
        let parent = CALayer(), layer = CALayer()
        parent.addSublayer(layer)
        fade(layer, duration: 1)
        for (outer, own) in [(1, 1), (1, 0.5), (0.5, 0.5), (0, 1)] as [(Float, Float)] {
            parent.speed = outer
            layer.speed = own
            XCTAssertEqual(try XCTUnwrap(layer.timingTracks(for: ["fade"]).first).speed, Double(outer * own), accuracy: 1e-6)
        }
    }

    func testWorkAfterAnimationsRunsInTheFirstFrameAfterTheyEnd() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        fade(layer, duration: 0.05)
        var ran = false
        LoomFrameCommit.afterAnimations(on: layer, keys: ["fade", "missing"]) { ran = true }
        LoomFrameCommit.frame(bracket: true) {}
        XCTAssertFalse(ran, "the work ran before the animation ended")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(ran, "the work ran outside a frame")
        var ranBeforeStep = false
        LoomFrameCommit.frame(bracket: true) { ranBeforeStep = ran }
        XCTAssertTrue(ranBeforeStep)
    }

    func testWorkAfterAnimationsStillRunsWhenFramesStop() {
        let layer = CALayer()
        LoomFrameCommit.beginFrames()
        fade(layer, duration: 0.05)
        var ran = false
        LoomFrameCommit.afterAnimations(on: layer, keys: ["fade"]) { ran = true }
        LoomFrameCommit.endFrames()
        let deadline = Date().addingTimeInterval(2)
        while !ran && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(ran)
    }

    func testFrameClockRunsWorkAfterAnimationsInItsFrame() {
        let clock = LoomFrameClock(view: NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)))
        let layer = CALayer()
        var ran = false
        let cancel = clock.add(maxFps: 0, fast: true) { _ in }
        defer { cancel() }
        LoomFrameCommit.beginFrames()
        defer { LoomFrameCommit.endFrames() }
        fade(layer, duration: 0.05)
        LoomFrameCommit.afterAnimations(on: layer, keys: ["fade"]) { ran = true }
        clock.deliver(CACurrentMediaTime())
        XCTAssertFalse(ran)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(ran, "the work ran outside a frame")
        clock.deliver(CACurrentMediaTime())
        XCTAssertTrue(ran)
    }
}
