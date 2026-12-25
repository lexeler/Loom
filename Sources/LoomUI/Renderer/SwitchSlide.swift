import Foundation
import LoomCore

final class SwitchSlide {
    private static let spring = MetalGlassSpring(response: 0.47, dampingFraction: 0.7)
    private static let easing = LoomCurve(kind: .timing("easeInOut"), duration: 0.2, delay: 0)

    private var link: ElementLink?
    private var turn = 0
    private var position = MetalGlassSpringValue(0)
    private var growth = Track(0.0)
    private var pull = Track(0.0)
    private(set) var place = 0.0
    private(set) var lift = 0.0
    private(set) var offset = 0.0
    private(set) var isMoving = false

    func update(_ e: Element, on: Bool, held: Bool, offset: Double, turn: Int, at time: Double, still: Bool) {
        let side = on ? 1.0 : 0, size = held && !still ? 1.0 : 0
        if still || link !== e.link || turn > self.turn + 1 {
            (position, growth, pull) = (MetalGlassSpringValue(side), Track(size), Track(offset))
        } else if position.target != side {
            position.retarget(side, spring: Self.spring, at: time)
        }
        (link, self.turn) = (e.link, turn)
        let settled = position.isSettled(at: time)
        place = settled ? side : position.value(at: time)
        lift = growth.aim(size, Self.easing, at: time)
        self.offset = pull.aim(offset, held ? nil : Self.easing, at: time)
        isMoving = !settled || growth.running || pull.running
    }
}

extension Ink {
    var switchTrack: Ink { 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.8 && hsb.s < 0.1 ? Ink(rgb: 0x8a8a8a, a) : self }
}
