import Foundation
import LoomCore

struct PointerLook: Equatable {
    var bar: ObjectIdentifier?
    var colored: ObjectIdentifier?
    var content: ObjectIdentifier?
    var chart: ObjectIdentifier?
    var chartPoint: CGPoint?
    var tilt: CGPoint?
    var tooltip: CGPoint?

    init(_ painter: Painter, at point: CGPoint?, tooltip: CGPoint?) {
        bar = painter.bar.shown.map(ObjectIdentifier.init)
        colored = painter.hoverColored.map(ObjectIdentifier.init)
        content = painter.hoverContent.map(ObjectIdentifier.init)
        if let e = painter.hovered, [.chart, .pieChart].contains(e.kind) { (chart, chartPoint) = (ObjectIdentifier(e), painter.chartPointer) }
        tilt = painter.tilts.isEmpty ? nil : point
        self.tooltip = tooltip
    }
}
