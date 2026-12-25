import Foundation
import LoomCore
import LoomGeometry

final class LoomOutsideGlassTouch {
    typealias Press = (Element, LoomTransform3D?, LoomGlassPressMotion) -> Bool

    private(set) weak var element: Element?
    private let start: CGPoint
    private let press: Press

    init?(on element: Element, at start: CGPoint, press: @escaping Press) {
        self.element = element
        self.start = start
        self.press = press
        guard update(start, tracking: true, animated: true) else { return nil }
    }

    func drag(to point: CGPoint) { update(point, tracking: true, animated: false) }

    func end(animated: Bool) { update(start, tracking: false, animated: animated) }

    @discardableResult
    private func update(_ point: CGPoint, tracking: Bool, animated: Bool) -> Bool {
        guard let element else { return false }
        let delta = LoomGlassTouchPlan.delta(from: start, to: point, tracking: tracking)
        let stretch = tracking ? LoomGlassTouchPlan.stretch(size: element.frame.size, tracking: tracking, delta: delta) : nil
        return press(element, stretch?.transform, LoomGlassTouchPolicy.motion(animated: animated, tracking: tracking))
    }
}
