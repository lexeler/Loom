import Foundation
import LoomCore
import LoomNavigation

struct BackSwipe {
    private var tracker: LoomSwipeTracker?
    private var last: Double?

    var isTracking: Bool { tracker != nil }

    private static func distance(_ dx: Double, on page: Page) -> CGFloat {
        LoomSwipeTracker.fingerDelta(scrollingDeltaX: CGFloat(dx), inverted: true, rightToLeft: page.window.rightToLeft)
    }

    mutating func continues(at time: Double, within timeout: Double) -> Bool {
        defer { last = time }
        return last.map { (0...timeout).contains(time - $0) } == true
    }

    mutating func begin(on page: Page, dx: Double, at time: Double) {
        let tracker = LoomSwipeTracker(fingerDelta: Self.distance(dx, on: page), at: time)
        guard tracker.direction == .back else { return }
        self.tracker = tracker
        _ = page.drag(by: 0)
    }

    mutating func track(on page: Page, dx: Double, at time: Double) {
        tracker?.track(fingerDelta: Self.distance(dx, on: page), at: time)
        if let distance = tracker?.distance { tracker?.settle(at: page.drag(by: distance)) }
    }

    mutating func drop() { tracker = nil }

    mutating func end(on page: Page?, at time: Double, cancelled: Bool) -> Bool {
        defer { (tracker, last) = (nil, nil) }
        guard let tracker, let page else { return false }
        return tracker.ending(width: page.window.viewport.width, at: time, cancelled: cancelled, flings: true).phase == .committed
    }
}

extension Screen {
    fileprivate func keepsSwipe(at p: CGPoint) -> Bool {
        strip(at: p) != nil || child(p, stoppingAt: { _ in false }).map { $0.keepsSwipe(at: $0.local(p)) } == true
    }
}

extension Desktop {
    private static var backSwipe: BackSwipe {
        get { window.backSwipe }
        set { window.backSwipe = newValue }
    }

    static func wheel(_ p: CGPoint, dx: Double, dy: Double, precise: Bool, modifiers: UInt32) {
        let time = screen?.clock.now ?? 0
        if backSwipe.isTracking, let page = layers.last?.page {
            if precise { backSwipe.track(on: page, dx: dx, at: time) }
            return
        }
        let page = precise && Screen.reportsLift ? layers.last?.page : nil
        let begins = page.map { !backSwipe.continues(at: time, within: $0.window.scrollRouter.gestureTimeout) } == true
        let taken = screen?.scroll(p, dx: dx, dy: dy, precise: precise, modifiers: modifiers)
        guard begins, taken == false, let page, page.goesBack, (page.sections?.selected ?? 0) == 0, !isTurning, abs(dx) > abs(dy), !page.window.keepsSwipe(at: p) else { return }
        backSwipe.begin(on: page, dx: dx, at: time)
    }

    static func liftScroll(cancelled: Bool = false) -> Bool {
        guard backSwipe.isTracking else {
            _ = backSwipe.end(on: nil, at: 0, cancelled: cancelled)
            return false
        }
        let page = layers.last?.page
        if !backSwipe.end(on: page, at: screen?.clock.now ?? 0, cancelled: cancelled) || !close() { page?.returnToRest() }
        return true
    }

    static func dropSwipe() {
        guard backSwipe.isTracking else { return }
        backSwipe.drop()
        layers.last?.page?.rest()
    }
}
