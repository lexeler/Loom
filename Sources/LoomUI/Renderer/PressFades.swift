import Foundation
import LoomCore

public struct PressFades {
    private struct Fade {
        weak var element: Element?
        let from: Double
        let to: Double
        let start: Double

        var duration: Double { LoomPressFeedback.fadeDuration(pressed: to < 1) }

        func opacity(at time: Double) -> Double { !isRunning(at: time) ? to : from + (to - from) * PressFades.curve.value(at: (time - start) / duration) }

        func isRunning(at time: Double) -> Bool { !PressFades.areInstant && time - start < duration }
    }

    public static var areInstant = false
    private static let curve = LoomTimingCurve(.named("default"))

    private var fades: [Fade] = []

    var isEmpty: Bool { fades.isEmpty }

    mutating func update(pressed: Element?, at time: Double) {
        for i in fades.indices where fades[i].to < 1 && fades[i].element !== pressed {
            fades[i] = Fade(element: fades[i].element, from: fades[i].opacity(at: time), to: 1, start: time)
        }
        fades.removeAll { $0.element == nil || $0.to == 1 && !$0.isRunning(at: time) }
    }

    mutating func opacity(_ e: Element, to target: Double, at time: Double) -> (value: Double, isRunning: Bool) {
        let index = fades.firstIndex { $0.element === e }
        guard index != nil || target != 1 else { return (1, false) }
        var fade = index.map { fades[$0] } ?? Fade(element: e, from: 1, to: 1, start: time)
        if fade.to != target {
            fade = Fade(element: e, from: fade.opacity(at: time), to: target, start: time)
            if let index { fades[index] = fade } else { fades.append(fade) }
        }
        return (fade.opacity(at: time), fade.isRunning(at: time))
    }
}

extension Painter {
    var pressLook: Element? {
        guard let pressed, pressed !== leftPress else { return nil }
        return pressed
    }

    func dim(_ e: Element, _ c: inout Canvas) {
        guard pressed != nil || !fades.isEmpty else { return }
        let dims = pressLook === e && PressScales.dims(e) && !answersWithGlass(e)
        guard dims || !fades.isEmpty else { return }
        let shown = fades.opacity(e, to: dims ? Double(e.style.pressOpacity) : 1, at: time)
        c.alpha *= shown.value
        if shown.isRunning { again(1.0 / 60) }
    }
}
