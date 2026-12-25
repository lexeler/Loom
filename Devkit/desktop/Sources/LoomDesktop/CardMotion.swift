import CLoomHost
import Foundation
import LoomCore

struct CardMotion {
    private let entrance: [ModalLayerAnimation]
    private var opened: Double?
    private var left: (opacity: Double, time: Double?)?
    private(set) var whole = Pose()
    private(set) var card = Pose()
    private(set) var isRunning = false

    init() { (entrance, opened) = ([], -.infinity) }

    init(_ appear: LoomModalAppear, still: Bool) {
        entrance = still ? [] : ModalEntrance(appear, to: .zero, fullScreen: false).container
        whole.opacity = 0
    }

    var leaves: Bool { left != nil }

    mutating func leave() -> Bool {
        left = (whole.opacity, nil)
        return whole.opacity > 0 && !PressFades.areInstant
    }

    mutating func advance(to time: Double) {
        let start = opened ?? time
        opened = start
        card = Pose()
        for animation in entrance { card.add(animation, at: time - start) }
        if let left {
            let start = left.time ?? time
            self.left = (left.opacity, start)
            whole.opacity = left.opacity
            whole.add(ModalExit.fade, at: time - start)
            isRunning = time - start < ModalExit.fade.duration
        } else {
            whole.opacity = 1
            whole.add(ModalEntrance.backdrop, at: time - start)
            isRunning = ([ModalEntrance.backdrop] + entrance).contains { time - start < $0.duration }
        }
    }

    func poses(dimmed: Double) -> [String: Pose] {
        var poses = isRunning ? ["whole": whole, "card": card] : [:]
        if dimmed > 0, dimmed < 1 { poses["dim"] = Pose(opacity: dimmed) }
        return poses
    }
}

extension Screen {
    func depart(_ closed: ArraySlice<Desktop.Layer>, fades: Bool) {
        parent = nil
        for layer in closed {
            Desktop.screen?.flights?.end(in: layer.document)
            if fades, let card = layer.card, card.leave() { departures.append(card) }
            departures += layer.screen.departures
            layer.screen.departures = []
        }
    }
}
