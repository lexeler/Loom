import CLoomHost
import Foundation
import LoomCore

protocol LeavingCard: AnyObject {
    var window: Screen { get }
    func moves(under light: inout Double, at time: Double) -> Bool
}

extension Painter {
    func paintDepartures(on canvas: Canvas) {
        for card in departures { card.window.repaint(in: screen, at: time, on: canvas, flights) }
    }

    func host(_ child: Painter, isBelow: Bool) {
        let pose = isBelow ? poses["below"] : poses["card"] ?? poses["page"]
        child.drift = CGPoint(x: drift.x + CGFloat(pose?.x ?? 0), y: drift.y + CGFloat(pose?.y ?? 0))
    }
}

extension Screen {
    var departures: [LeavingCard] {
        get { painter.departures }
        set { painter.departures = newValue }
    }

    fileprivate func repaint(in size: CGSize, at time: Double, on canvas: Canvas, visible: Area = .everywhere, _ flights: Flights?) {
        painter.time = time
        painter.hostMenu = nil
        (painter.flights, painter.flightsPaint) = (flights, nil)
        painter.embed = { [weak self] name, _, canvas, rect, radii, visible in
            guard let child = self?.nested[name] else { return false }
            canvas.clipping(rect, radii) { child.repaint(in: rect.size, at: time, on: $0.moved(Double(rect.minX), Double(rect.minY), opacity: 1), visible: visible, flights) }
            return true
        }
        let root = session.layout(in: size)
        if let wake = painter.paint(root, size: size, background: paintsBackground ? background : .clear, on: canvas, visible: visible) { RenderWindows.current.wake(after: wake) }
        if flights != nil { painter.animations.end() }
    }
}
