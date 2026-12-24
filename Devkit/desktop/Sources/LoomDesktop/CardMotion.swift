import CLoomHost
import Foundation
import LoomCore

struct CardMotion {
    struct Pose: Equatable {
        var y = 0.0
        var opacity = 1.0

        mutating func add(_ animation: ModalLayerAnimation, at elapsed: Double) {
            let progress = ModalLayerAnimation.curve(duration: animation.duration, springs: animation.springs).progress(at: elapsed)
            switch animation.change {
            case let .opacity(from, to): opacity *= Double(from).blended(Double(to), progress)
            case let .position(from, to): y += Double(from.y).blended(Double(to.y), progress)
            case .scaleX, .scaleY: break
            }
        }
    }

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

extension Painter {
    func paintDepartures(on canvas: Canvas) {
        for card in departures { card.window.repaint(in: screen, at: time, on: canvas) }
    }

    func host(_ child: Painter, isBelow: Bool, in rect: CGRect, _ shift: Affine, on canvas: Canvas) {
        child.lift = lift + (isBelow ? 0 : poses["card"]?.y ?? 0)
        child.holdsMenus = !isBelow && (holdsMenus || !departures.isEmpty)
        guard child.holdsMenus else { return }
        heldMenus.append {
            canvas.clipping(rect, Radii()) { inner in
                var inner = inner
                inner.t = shift.then(canvas.t)
                child.paintMenus(on: inner)
            }
        }
    }

    func paintMenus(on canvas: Canvas) {
        for paint in heldMenus { paint() }
        heldMenus = []
        editMenus(on: canvas)
    }
}

extension Screen {
    var departures: [Card] {
        get { painter.departures }
        set { painter.departures = newValue }
    }

    func depart(_ closed: ArraySlice<Desktop.Layer>, fades: Bool) {
        parent = nil
        for layer in closed {
            if fades, let card = layer.card, card.leave() { departures.append(card) }
            departures += layer.screen.departures
            layer.screen.departures = []
        }
    }

    fileprivate func repaint(in size: CGSize, at time: Double, on canvas: Canvas) {
        painter.time = time
        painter.hostMenu = nil
        painter.embed = { [weak self] name, _, canvas, rect, radii in
            guard let child = self?.nested[name] else { return false }
            child.painter.holdsMenus = false
            canvas.clipping(rect, radii) { child.repaint(in: rect.size, at: time, on: $0.moved(Double(rect.minX), Double(rect.minY), opacity: 1)) }
            return true
        }
        let root = session.layout(in: size)
        if let wake = painter.paint(root, size: size, background: paintsBackground ? background : .clear, on: canvas) { loom_host_wake(wake) }
    }
}
