import Foundation
import LoomCore

struct BoxShadow {
    let plan: LoomShadowPlan
    let ink: Ink

    init?(_ plan: LoomShadowPlan?, _ palette: Palette, opacity: Double? = nil) {
        guard let plan else { return nil }
        self.plan = plan
        ink = palette.ink(plan.color, "black").faded(opacity ?? Double(plan.opacity))
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii) {
        if plan.usesPath { c.shadow(bounds, radii, dx: Double(plan.offset.width), dy: Double(plan.offset.height), blur: Double(plan.radius), ink) }
    }
}

enum BoxEdge {
    case line(Double, stroke: Double?, clipped: Bool, dash: [Double], phase: Double, trim: StrokeTrim?)
    case sides(Insets, clipped: Bool)
    case moving([CGRect], clipped: Bool)

    init?(_ e: Element, _ shown: Moving? = nil) {
        let s = e.style
        if s.borderSides.fields != nil {
            self = shown?.sides.map { BoxEdge.moving($0, clipped: s.clip) } ?? .sides(Insets(borderSides: s.borderSides), clipped: s.clip)
            return
        }
        let width = shown?.border ?? Double(s.borderWidth)
        let strokeDash = LoomStrokeDash(s.dash)
        guard e.kind != .segments, width > 0, let dash = LoomStrokeDash.borderIntervals(strokeDash?.pattern ?? []) else { return nil }
        let strokes = LoomBoxBorder.usesStroke(e)
        let phase = (strokes ? shown?.dashPhase : nil) ?? strokeDash?.phase ?? 0
        let trim = strokes ? shown?.pathStroke : nil
        self = .line(width, stroke: strokes ? shown?.strokeWidth : nil, clipped: s.clip, dash: dash, phase: phase, trim: trim)
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ ink: Ink) {
        func inside(_ clipped: Bool, _ paint: (Canvas) -> Void) {
            if clipped, !radii.isZero { c.clipping(bounds, radii, paint) } else { paint(c) }
        }
        switch self {
        case let .line(width, stroke, clipped, dash, phase, trim):
            if stroke != nil || trim != nil || (phase != 0 && dash.contains { $0 > 0 }) {
                let line = stroke ?? width
                func draw(_ canvas: Canvas) { canvas.strokeBox(bounds, radii, border: width, width: line, ink: ink, dash: dash, phase: phase, trim: trim) }
                if clipped, line > width { c.clipping(bounds, radii, draw) } else { draw(c) }
            } else {
                c.fill(bounds, radii, nil, border: width, borderInk: ink, dash: dash)
            }
        case let .sides(sides, clipped):
            inside(clipped) { canvas in
                for rect in sides.fittedBorderRects(in: bounds.size) { canvas.fill(rect, ink) }
            }
        case let .moving(rects, clipped):
            inside(clipped) { $0.fill(rects.map { $0.intersection(bounds) }, ink) }
        }
    }
}

final class BoxLook {
    private let ink: Ink?
    private let shadow: BoxShadow?
    private let edge: BoxEdge?
    private let line: Ink
    private let colors: Value
    private var gradient: (size: CGSize, value: Gradient?)?

    init?(_ e: Element, _ ink: Ink?, _ shadow: BoxShadow?, _ palette: Palette) {
        let s = e.style
        #if os(Android)
        guard s.gradient.isNull else { return nil }
        #else
        let type = s.gradient.fields?["type"]?.text
        guard type != "wallpaper", type != "shimmer", s.gradient.fields?["space"] == nil else { return nil }
        #endif
        self.ink = ink
        self.shadow = shadow
        edge = BoxEdge(e)
        line = palette.ink(s.borderColor, "separator")
        colors = s.gradient
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ palette: Palette) -> (() -> Void)? {
        shadow?.paint(c, bounds, radii)
        let gradient = gradient(bounds, palette)
        c.fill(bounds, radii, gradient == nil ? ink : nil, gradient: gradient)
        guard let edge else { return nil }
        return { [line] in edge.paint(c, bounds, radii, line) }
    }

    private func gradient(_ bounds: CGRect, _ palette: Palette) -> Gradient? {
        guard !colors.isNull else { return nil }
        if let gradient, gradient.size == bounds.size { return gradient.value }
        let made = Painter.gradient(colors, bounds, palette)
        gradient = (bounds.size, made)
        return made
    }
}
