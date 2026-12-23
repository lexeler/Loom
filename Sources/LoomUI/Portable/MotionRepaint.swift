import LoomCore

struct LoomStyleMotion {
    let animates: Bool
    let recolor: LoomCurve?

    init(_ s: ElementStyle, held: Bool) {
        animates = s.animation > 0 && !held
        recolor = held ? nil : s.colorCurve
    }

    var runs: Bool { animates || recolor != nil }

    func curve(_ s: ElementStyle, limit: Double) -> LoomCurve? {
        animates ? s.animationCurve ?? LoomCurve(kind: .timing("default"), duration: min(s.animation, limit), delay: 0) : nil
    }

    func duration(_ s: ElementStyle) -> Double {
        animates ? s.animation : recolor?.duration ?? 0
    }

    func stepsPixels(_ s: ElementStyle, from opacity: Float) -> Bool {
        animates && opacity == 0 && s.opacity > 0 && s.animationAppear == "pixelSteps"
    }
}

struct LoomMotionRepaint: Equatable {
    enum Layer {
        case plain, linearBar, checkbox, special
    }

    enum Route {
        case uniforms, control, plain, full
    }

    struct Steps: OptionSet {
        let rawValue: UInt8

        static let background = Steps(rawValue: 1)
        static let chartRange = Steps(rawValue: 2)
        static let opacity = Steps(rawValue: 4)
        static let transform = Steps(rawValue: 8)
        static let value = Steps(rawValue: 16)
        static let cube = Steps(rawValue: 32)
        static let cubeFace = Steps(rawValue: 64)
    }

    let route: Route
    let steps: Steps

    init(_ e: Element, layer: Layer, shaded: Bool, surfaced: Bool, turned: @autoclosure () -> Bool, turnsCube: @autoclosure () -> Bool, inCube: @autoclosure () -> Bool) {
        let paints = e.dirty.contains(.paint), moves = e.dirty.contains(.transform)
        let fade: Steps = e.dirty.contains(.opacity) ? .opacity : []
        if paints, shaded {
            route = .uniforms
            steps = moves ? fade.union(.transform) : fade
            return
        }
        let chart = e.kind == .chart || e.kind == .chartPreview
        var drawn: Steps = paints && e.kind != .radialProgress ? .background : []
        if moves, chart { drawn.insert(.chartRange) }
        if shaded || surfaced {
            route = .full
        } else if layer == .linearBar || layer == .checkbox {
            route = .control
            drawn.formUnion(fade)
            if moves {
                drawn.insert(.value)
                if LoomMotionRepaint.leavesItsPlace(e.style) || turned() { drawn.insert(.transform) }
            }
        } else if layer == .plain || chart, !e.style.hasSurface {
            route = .plain
            drawn.formUnion(fade)
            if moves {
                drawn.insert(.transform)
                if e.style.cube != .null || turnsCube() { drawn.insert(.cube) }
            }
            if inCube() { drawn.insert(.cubeFace) }
        } else {
            route = .full
        }
        steps = drawn
    }

    static func leavesItsPlace(_ s: ElementStyle) -> Bool {
        s.scale != 1 || s.rotation != 0 || s.offsetX != 0 || s.offsetY != 0
    }

    static func standsAlone(_ e: Element, shaded: Bool, surfaced: Bool, recolors: @autoclosure () -> Bool, carriesChildren: @autoclosure () -> Bool) -> Bool {
        let paints = e.dirty.contains(.paint)
        guard e.rendered, e.dirty.rawValue != 0, e.dirty.isSubset(of: [.paint, .opacity, .transform]),
              shaded ? paints && e.uniformPaint : !paints || (e.backgroundPaint && recolors()) || (e.progressPaint && e.kind == .radialProgress),
              e.children.isEmpty || (!paints && carriesChildren()) else { return false }
        return (!surfaced || e.dirty == .paint) && e.kind != .textField && e.kind != .particles
    }
}
