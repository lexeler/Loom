import Foundation
import LoomCore

protocol PressedHost: AnyObject {
    var pressScale: CGFloat { get }
    func press(_ change: LoomPressScale)
}

public struct PressScales {
    private struct Motion {
        weak var element: Element?
        let from: Double
        let to: Double
        let start: Double

        func scale(at time: Double) -> Double {
            isMoving(at: time) ? to + (from - to) * LoomPressFeedback.springCurve.remaining(at: max(0, time - start)) : to
        }

        func isMoving(at time: Double) -> Bool { from != to && time - start < LoomPressFeedback.springDuration }
    }

    private(set) weak var target: Element?
    private weak var host: PressedHost?
    private var held: Element?
    private var isDown = false
    private var reducesMotion = false
    private var motions: [Motion] = []

    var isEmpty: Bool { motions.isEmpty }

    static func dims(_ e: Element) -> Bool {
        guard LoomPressFeedback.applies(to: e), !Field.takes(e), !LoomPressFeedback.scales(e) else { return false }
        return LoomPressFeedback.dims(e, recolored: LoomPressFeedback.recolors(e, byDefault: false), hasDefaultFeedback: false)
    }

    private static func scales(_ e: Element) -> Bool {
        LoomPressFeedback.applies(to: e) && !e.style.disabled && LoomPressFeedback.scales(e)
    }

    mutating func begin(_ e: Element, at time: Double, reducesMotion: Bool, allowed: Bool = true, on host: PressedHost? = nil) {
        end(at: time)
        guard allowed, Self.scales(e) else { return }
        target = e
        self.host = host
        held = host.map { _ in e }
        self.reducesMotion = reducesMotion
        track(inside: true, at: time)
    }

    mutating func track(inside: Bool, at time: Double) {
        guard let e = target else { return }
        if let host {
            guard let change = LoomPressScale(e.style.pressScale, pressed: inside, isDown: isDown, current: host.pressScale, still: reducesMotion) else { return }
            isDown = inside
            return host.press(change)
        }
        let index = motions.firstIndex { $0.element === e }, old = index.map { motions[$0] }
        let scale = inside ? e.style.pressScale : CGFloat(old?.to ?? 1), current = old.map { CGFloat($0.scale(at: time)) }
        guard let change = LoomPressScale(scale, pressed: inside, isDown: isDown, current: current, still: reducesMotion) else { return }
        isDown = inside
        if let index { motions.remove(at: index) }
        motions.append(Motion(element: e, from: Double(change.from), to: Double(change.to), start: time))
    }

    mutating func end(at time: Double) {
        track(inside: false, at: time)
        (target, host, held) = (nil, nil, nil)
        isDown = false
    }

    mutating func removeSettled(at time: Double) {
        guard !motions.isEmpty else { return }
        motions.removeAll { $0.element == nil || $0.to == 1 && !$0.isMoving(at: time) }
    }

    func current(_ e: Element, at time: Double) -> (scale: Double, isMoving: Bool)? {
        guard !motions.isEmpty, let motion = motions.first(where: { $0.element === e }) else { return nil }
        return (motion.scale(at: time), motion.isMoving(at: time))
    }
}
