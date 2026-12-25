import CLoomHost
import Foundation
import LoomCore

enum RaisedPlane: Hashable {
    case view
    case scroll(ObjectIdentifier)
}

struct RaisedLayer {
    struct Presented {
        let element: Element
        let origin: CGPoint
        let isForeground: Bool
        let parts: Painter.RaisedParts
        let takes: (CGPoint) -> Bool
    }

    let screen: Screen
    var plane = RaisedPlane.view
    var presented: Presented?
}

extension Screen {
    func paint(_ layer: RaisedLayer, in rect: CGRect, _ radii: Radii, on canvas: Canvas, betweenFrames isBetween: Bool) {
        let child = layer.screen
        guard let presented = layer.presented else {
            if isBetween { child.betweenFrames { child.painter.paintRaised(layer.plane, in: rect, radii, on: canvas) } } else { child.painter.paintRaised(layer.plane, in: rect, radii, on: canvas) }
            return
        }
        func paint() { if child.painter.paint(presented, in: rect, radii, on: canvas) { isShielded = true } }
        if isBetween { child.betweenFrames(paint) } else { paint() }
    }
}
