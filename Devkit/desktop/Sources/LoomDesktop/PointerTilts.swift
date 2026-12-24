import Foundation
import LoomCore
import LoomGeometry

final class PointerTilts {
    struct Tilt {
        var matrix: Affine?
        var color: Ink?
        var visible: Bool
        var moving: Bool
    }

    private final class Binding {
        weak var element: Element?
        let link: ElementLink
        weak var reference: Element?
        var value = Value.null
        var rest = Value.null
        var controls = LoomPointerTransformControls()
        var spec = LoomPointerTransformSpec(value: .null)
        var state = LoomPointerTransformState()
        var colors: [Ink] = []
        var generation = -1
        var paint = 0
        var ran = false

        init(_ e: Element) {
            element = e
            link = e.link
        }
    }

    private let nodes: Set<Int32>
    private var bindings: [ObjectIdentifier: Binding] = [:]
    private var targets: [ObjectIdentifier: SIMD3<Double>] = [:]
    private var paint = 0
    private var time = 0.0
    private var elapsed = 0.0
    private var reducesMotion = false
    private(set) var specifications = 0
    var pointer: CGPoint?
    var scale = 1.0
    var bodies: ElementBodies?

    init(_ document: Document) {
        nodes = document.uses(.pointerTransform) ? document.memoized("tiltedNodes") { document.nodes(using: .pointerTransform) } : []
    }

    var isEmpty: Bool { nodes.isEmpty }

    func begin(at time: Double, reducesMotion: Bool) {
        guard !nodes.isEmpty else { return }
        bindings = bindings.filter { $0.value.paint == paint }
        targets.removeAll(keepingCapacity: true)
        paint += 1
        elapsed = min(0.1, max(0, time - self.time))
        self.time = time
        self.reducesMotion = reducesMotion
    }

    func tilt(_ e: Element, _ palette: Palette, _ generation: Int) -> Tilt? {
        guard !nodes.isEmpty, nodes.contains(e.node), case let .record(fields) = e.style.pointerTransform, let reference = Self.reference(e, fields["reference"]?.asString) else { return nil }
        let binding = bind(e, to: reference)
        if binding.value != e.style.pointerTransform || binding.generation != generation {
            let (rest, controls) = LoomPointerTransformControls.split(e.style.pointerTransform)
            binding.value = e.style.pointerTransform
            binding.controls = controls
            if binding.rest != rest || binding.generation != generation {
                binding.rest = rest
                binding.spec = LoomPointerTransformSpec(value: rest)
                binding.colors = Self.colors(fields["colors"], palette)
                binding.generation = generation
                specifications += 1
            }
        }
        _ = binding.state.apply(binding.controls)
        advance(binding, toward: reference)
        let state = binding.state, spec = binding.spec, anchor = e.style.transformAnchor
        let pose = state.compose(spec: spec, size: e.frame.size, backingScale: CGFloat(scale))
        return Tilt(matrix: pose.transform.map { Self.flat($0, size: e.frame.size, anchor: anchor, turns: spec.rotate != 0) },
                    color: state.colorIndex(spec: spec, count: binding.colors.count).map { binding.colors[$0] },
                    visible: pose.shiftVisible || !spec.hidesWithoutShift, moving: state.moving)
    }

    private static func reference(_ e: Element, _ id: String?) -> Element? {
        guard let id else { return e }
        var node: Element? = e
        while let x = node, x.style.id != id { node = x.parent }
        return node
    }

    private static func colors(_ value: Value?, _ palette: Palette) -> [Ink] {
        guard let items = value?.asList, items.count <= 4096 else { return [] }
        let inks = items.compactMap { ColorRef($0).flatMap { palette.ink($0) } }
        return inks.count == items.count ? inks : []
    }

    private func bind(_ e: Element, to reference: Element) -> Binding {
        let id = ObjectIdentifier(e)
        if let known = bindings[id], known.element === e, known.link === e.link, known.reference === reference { return known }
        let made = Binding(e)
        if let peer = bindings.values.first(where: { $0.reference === reference }) {
            made.state.adopt(peer.state)
            made.ran = peer.ran && peer.paint != paint
        }
        made.reference = reference
        bindings[id] = made
        return made
    }

    private func advance(_ binding: Binding, toward reference: Element) {
        guard binding.paint != paint else { return }
        binding.paint = paint
        if reducesMotion {
            binding.state.reset()
        } else {
            binding.state.target = binding.state.suspended ? .zero : target(reference)
            if binding.ran, binding.state.moving { binding.state.step(spec: binding.spec, dt: elapsed) }
        }
        binding.ran = binding.state.moving
    }

    private func target(_ reference: Element) -> SIMD3<Double> {
        let id = ObjectIdentifier(reference)
        if let known = targets[id] { return known }
        var state = LoomPointerTransformState()
        if let pointer, !reference.style.hidden, !reference.style.disabled {
            let point = reference.layoutParent.map { Painter.content($0, bodies).inverse?.apply(pointer) } ?? pointer
            if let point = point.map({ CGPoint(x: $0.x, y: $0.y - PinnedRow.shift(of: reference)) }) { state.aimNormalized(localPoint: point, frame: reference.frame) }
        }
        targets[id] = state.target
        return state.target
    }

    static func flat(_ m: LoomTransform3D, size: CGSize, anchor: CGPoint, turns: Bool) -> Affine {
        let x = Double(size.width * anchor.x), y = Double(size.height * anchor.y)
        if let leaning = Affine(leaning: m, over: size) { return Affine.translation(-x, -y).then(leaning).then(.translation(x, y)) }
        var flat = Affine(flat: m.flattened(around: .zero))
        if !turns { (flat.b, flat.c) = (0, 0) }
        return Affine.translation(-x, -y).then(flat).then(.translation(x, y))
    }
}
