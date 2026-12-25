import CLoomHost
import Foundation
import LoomCore

struct WantedShake {
    let whole: Bool
    let silent: Bool
}

struct Shakes {
    private struct Shake {
        let link: ElementLink
        let cell: Int?
        let start: Double
    }

    private var shakes: [Shake] = []

    var isEmpty: Bool { shakes.isEmpty }

    mutating func begin(_ e: Element, cell: Int? = nil, at time: Double) {
        shakes.removeAll { $0.link.element === e && $0.cell == cell }
        shakes.append(Shake(link: e.link, cell: cell, start: time))
    }

    mutating func removeSettled(at time: Double) {
        shakes.removeAll { $0.link.element == nil || time - $0.start >= LoomShakeMotion.duration }
    }

    func offset(_ e: Element, cell: Int? = nil, at time: Double) -> Double? {
        guard let shake = shakes.first(where: { $0.link.element === e && $0.cell == cell }) else { return nil }
        return LoomShakeMotion.offset(at: max(0, time - shake.start))
    }
}

extension Painter {
    func shaken(_ e: Element, cell: Int? = nil, _ canvas: Canvas) -> Canvas {
        guard !shakes.isEmpty, let offset = shakes.offset(e, cell: cell, at: time) else { return canvas }
        var c = canvas
        c.t = c.t.moved(offset, 0)
        again(1.0 / 60)
        return c
    }
}

extension Screen {
    public func wantShake(_ id: String, silent: Bool) {
        wantedShakes[id] = WantedShake(whole: false, silent: silent)
        loom_host_redraw()
    }

    public func wantShakeWhole(_ id: String, silent: Bool) {
        wantedShakes[id] = WantedShake(whole: true, silent: silent)
        loom_host_redraw()
    }

    func shake(_ id: String, whole: Bool = false, silent: Bool) {
        guard let root = runtime.root else {
            if !silent { Self.beep() }
            return
        }
        let action = whole ? LoomShakeMotion.wholePlan(id: id, in: root, silent: silent)
                           : LoomShakeMotion.plan(id: id, in: root, silent: silent)
        switch action {
        case .none: return
        case .beep: Self.beep()
        case let .codeFieldEmptyCell(found): shakeEmptyCell(found)
        case let .element(found, beep), let .whole(found, beep):
            painter.shakes.begin(found, at: clock.now)
            if beep { Self.beep() }
        case let .input(found, isSilent):
            painter.shakes.begin(found, at: clock.now)
            if !isSilent { Self.beep() }
        }
    }
}
