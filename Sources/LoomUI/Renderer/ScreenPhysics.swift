#if !os(Android)
import CLoomHost
import Foundation
import Loom2D
import LoomCore
import LoomUI

struct BodySyncStamp: Equatable {
    let changes: Int
    let moves: Int
    let rows: Int
    let scale: CGFloat
}

extension Screen: LoomPhysicsHost {
    #if !LOOM_PORTABLE
    public var effectBudget: LoomEffectBudget? { nil }
    #else
    public var effectBudget: LoomEffectBudget? { hostingView?.effectBudget }
    #endif
    public var pixelsPerPoint: CGFloat { scale }
    public var usesPortableEffects: Bool { true }
    public var physicsTheme: LoomTheme { painter.palette.loomTheme }

    public func beginPhysicsLetters(_ element: Element) -> LoomPhysicsLetters? {
        let key = ObjectIdentifier(element)
        guard let letters = DesktopPhysicsLetters(element: element, type: type, onEnd: { [weak self] in
            self?.physicsLetterSets.removeValue(forKey: key)
        }) else { return nil }
        physicsLetterSets[key] = WeakPhysicsLetters(value: letters)
        return letters
    }

    func activePhysicsLetters(for element: Element) -> DesktopPhysicsLetters? {
        let key = ObjectIdentifier(element)
        guard let letters = physicsLetterSets[key]?.value, letters.isActive else {
            physicsLetterSets.removeValue(forKey: key)
            return nil
        }
        return letters
    }

    func paintConfetti(in container: Element, _ canvas: Canvas) {
        guard container.style.physics != .null, let samples = physicsSimulation?.particleSamples(in: container), !samples.isEmpty else { return }
        let area = canvas.t.area(CGRect(origin: .zero, size: container.frame.size))
        loom_clip_push(Float(area.left), Float(area.top), Float(area.width), Float(area.height))
        defer { loom_clip_pop() }
        for sample in samples {
            let ink = Ink(rgb: sample.rgb, Double(sample.alpha))
            let px = Double(sample.px), py = Double(sample.py)
            let axx = Double(sample.axx), axy = Double(sample.axy)
            let ayx = Double(sample.ayx), ayy = Double(sample.ayy)
            let polygon: [CGPoint]
            if sample.shape == 1 {
                polygon = (0..<12).map { step in
                    let angle = 2 * Double.pi * Double(step) / 12
                    let u = cos(angle), v = sin(angle)
                    return CGPoint(x: px + u * axx + v * ayx, y: py + u * axy + v * ayy)
                }
            } else {
                polygon = [
                    CGPoint(x: px - axx - ayx, y: py - axy - ayy),
                    CGPoint(x: px + axx - ayx, y: py + axy - ayy),
                    CGPoint(x: px + axx + ayx, y: py + axy + ayy),
                    CGPoint(x: px - axx + ayx, y: py - axy + ayy),
                ]
            }
            canvas.fill(polygon, ink)
        }
    }

    func paintPhysicsLetters(_ element: Element, _ placed: Typesetter.Placed, _ canvas: Canvas, _ visible: Area) -> Bool {
        activePhysicsLetters(for: element)?.draw(placed, canvas, visible) == true
    }

    func makePhysics() -> LoomPhysicsSimulation? {
        guard LoomPhysicsSimulation.applies(to: document) else { return nil }
        return LoomPhysicsSimulation(host: self, document: document, pointerTime: { [clock] in clock.now })
    }

    public func physicsPoint(_ point: CGPoint, in container: Element) -> CGPoint? { inside(point, of: container) }

    public func shownPoint(_ point: CGPoint, of container: Element) -> CGPoint { window(container).apply(point) }

    public func interactiveElement(at point: CGPoint) -> Element? { hit(point, Self.interactive)?.element }

    public func handlePhysics(_ name: String, _ arguments: [Value]) { _ = runtime.handle(name, arguments) }

    public func physicsPictureChanged() { loom_host_redraw() }

    func pressBody(at p: CGPoint) -> Bool { physicsSimulation?.pointerDown(at: p) == true }

    func dragBody(to p: CGPoint, held: Bool) -> Bool {
        guard let physicsSimulation, physicsSimulation.holdsPointer else { return false }
        return held ? physicsSimulation.pointerDragged(to: p) : physicsSimulation.pointerUp(at: p)
    }

    func releaseBody(at p: CGPoint) -> Bool { physicsSimulation?.pointerUp(at: p) == true }

    func cancelBody() { physicsSimulation?.pointerCancelled() }
}

private extension Palette {
    var loomTheme: LoomTheme {
        LoomTheme(colors: colors.mapValues {
            LoomColor.loomSRGB(red: CGFloat($0.r), green: CGFloat($0.g), blue: CGFloat($0.b), alpha: CGFloat($0.a))
        }, isDark: isDark)
    }
}

extension LoomPhysicsSimulation: ElementBodies {
    func placement(of element: Element) -> BodyPlacement? {
        pose(of: element).map { BodyPlacement(shift: CGPoint(x: $0.dx, y: $0.dy), cos: Double($0.cos), sin: Double($0.sin)) }
    }

    func hides(_ element: Element) -> Bool { isBroken(element) }

    func chains(in container: Element) -> [BodyChain] {
        chainLines(in: container).map { BodyChain(points: $0.points, width: Double($0.width), color: $0.color.flatMap { ColorRef($0) }) }
    }

    func softBodies(in container: Element) -> [SoftBody] { deformableLooks(in: container).map(SoftBody.init) }

    func softBody(of element: Element) -> SoftBody? { deformableLook(of: element).map(SoftBody.init) }

    func camera(of container: Element) -> Affine? {
        camera(of: container).map { Affine.scale(Double($0.zoom), Double($0.zoom)).then(.translation(Double($0.offset.x), Double($0.offset.y))) }
    }
}

private extension SoftBody {
    init(_ look: LoomDeformableLook) {
        element = look.element
        switch look.form {
        case let .body(outline): form = .body(outline)
        case let .edges(edges, width): form = .edges(edges, width: Double(width))
        case let .particles(centers, radius): form = .particles(centers, radius: Double(radius))
        }
    }
}
#else
import Foundation

extension Screen {
    func pressBody(at p: CGPoint) -> Bool { false }
    func dragBody(to p: CGPoint, held: Bool) -> Bool { false }
    func releaseBody(at p: CGPoint) -> Bool { false }
    func cancelBody() {}
}
#endif
