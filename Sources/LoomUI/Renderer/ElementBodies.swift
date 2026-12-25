import CLoomHost
import Foundation
import LoomCore

struct BodyPlacement {
    let shift: CGPoint
    let turn: Affine
    private let whole: Affine?

    init(pose: Affine) { (shift, turn, whole) = (.zero, Affine(), pose) }

    init(shift: CGPoint, cos: Double, sin: Double) {
        self.shift = shift
        turn = Affine(a: cos, b: sin, c: -sin, d: cos)
        whole = nil
    }

    func pose(_ look: Turn, _ frame: CGRect) -> Affine {
        if let whole { return whole }
        var own = look
        (own.x, own.y, own.angle) = (0, 0, 0)
        let x = Double(frame.midX), y = Double(frame.midY)
        return own.pose(frame).then(.translation(-x, -y)).then(turn).then(.translation(x + Double(shift.x), y + Double(shift.y)))
    }
}

struct BodyChain {
    let points: [CGPoint]
    let width: Double
    let color: ColorRef?
}

struct SoftBody {
    enum Form {
        case body([CGPoint])
        case edges([(CGPoint, CGPoint)], width: Double)
        case particles([CGPoint], radius: Double)
    }

    public let element: Element
    let form: Form
}

protocol ElementBodies: AnyObject {
    func placement(of element: Element) -> BodyPlacement?
    func hides(_ element: Element) -> Bool
    func chains(in container: Element) -> [BodyChain]
    func softBodies(in container: Element) -> [SoftBody]
    func softBody(of element: Element) -> SoftBody?
    func camera(of container: Element) -> Affine?
}

extension Affine {
    func inside(_ container: Element, _ bodies: ElementBodies?) -> Affine {
        let shown = bodies?.camera(of: container).map(then) ?? self
        guard container.kind.isScroll else { return shown }
        return shown.then(.translation(-Double(container.scrollOffset.x), -Double(container.scrollOffset.y)))
    }
}

extension Painter {
    func viewed(_ e: Element, _ t: Affine) -> Affine { bodies?.camera(of: e)?.then(t) ?? t }

    func viewed(_ e: Element, _ canvas: Canvas) -> Canvas {
        guard let camera = bodies?.camera(of: e) else { return canvas }
        var inner = canvas
        inner.t = camera.then(canvas.t)
        return inner
    }

    func chains(in e: Element, _ canvas: Canvas) {
        guard let bodies, e.style.physics != .null else { return }
        for chain in bodies.chains(in: e) {
            let ink = palette.ink(chain.color ?? .token("secondaryText"), "secondary")
            guard let first = chain.points.first, ink.a * canvas.alpha > 0 else { continue }
            loom_path_begin()
            canvas.move(Double(first.x), Double(first.y))
            for point in chain.points.dropFirst() { canvas.line(Double(point.x), Double(point.y)) }
            loom_path_stroke(ink.faded(canvas.alpha).packed, Float(chain.width * canvas.t.magnitude), 1, 1)
        }
        for soft in bodies.softBodies(in: e).reversed() { draw(soft, canvas) }
    }

    private func draw(_ soft: SoftBody, _ canvas: Canvas) {
        let ink = ink(soft.element), alpha = canvas.alpha * look(soft.element).opacity
        guard alpha > 0 else { return }
        switch soft.form {
        case let .body(outline):
            guard let ink else { return }
            var c = canvas
            c.alpha = alpha
            c.fill(outline, ink)
        case let .edges(edges, width):
            guard !edges.isEmpty else { return }
            loom_path_begin()
            for (from, to) in edges {
                canvas.move(Double(from.x), Double(from.y))
                canvas.line(Double(to.x), Double(to.y))
            }
            loom_path_stroke((ink ?? palette.ink(.token("systemTeal"), "accent")).faded(alpha).packed, Float(width * canvas.t.magnitude), 1, 0)
        case let .particles(centers, radius):
            loom_path_begin()
            for p in centers { canvas.contour(CGRect(x: Double(p.x) - radius, y: Double(p.y) - radius, width: 2 * radius, height: 2 * radius), Radii(radius)) }
            loom_path_fill((ink ?? Ink(0, 0, 0)).faded(alpha).packed, false)
        }
    }

    func isUnseen(_ e: Element) -> Bool {
        guard let bodies else { return false }
        if bodies.hides(e) { return true }
        guard let soft = bodies.softBody(of: e) else { return false }
        if case .body = soft.form { return false }
        return true
    }

    func bodyMask(_ e: Element, _ bounds: CGRect) -> ElementMask? {
        guard let bodies, case let .body(outline)? = bodies.softBody(of: e)?.form, let placed = bodies.placement(of: e) else { return nil }
        let x = e.layerFrame.midX + placed.shift.x, y = e.layerFrame.midY + placed.shift.y
        return .outline(outline.map { CGPoint(x: bounds.midX + $0.x - x, y: bounds.midY + $0.y - y) })
    }
}
