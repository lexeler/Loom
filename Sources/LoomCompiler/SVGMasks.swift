import Foundation
import LoomGeometry
import LoomCore

private struct SVGLeaf {
    let node: VectorNode
    let index: Int
    let transform: CGAffineTransform
    let opacity: Float
    let clips: [(index: Int32, transform: CGAffineTransform)]
    let hasEffect: Bool
}

private struct SVGMaskValue {
    let isAlpha: Bool
    let isLinear: Bool

    func callAsFunction(_ color: UInt32) -> Double { light(color) * Double(color & 0xff) / 255 }

    func light(_ color: UInt32) -> Double {
        if isAlpha { return 1 }
        func channel(_ shift: UInt32) -> Double {
            let v = Double(color >> shift & 0xff) / 255
            return !isLinear ? v : v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2125 * channel(24) + 0.7154 * channel(16) + 0.0721 * channel(8)
    }
}

extension SVGBuilder {
    mutating func maskReference(_ raw: String) -> XMLElement? {
        let value = raw.trimmed(newlines: true), lower = value.lowercased()
        guard lower != "none" else { return nil }
        guard lower.hasPrefix("url("), value.firstIndex(of: ")") == value.indices.last else {
            warn("mask takes only url(#id); \(value.prefix(32)) is ignored")
            return nil
        }
        guard let target = reference(value, kind: "mask") else {
            if lower.contains("#") { warn("missing mask reference") }
            return nil
        }
        guard expandsPaints else {
            warn("masks need more than the limits allow and are ignored")
            return nil
        }
        hasExpandedPaints = true
        return target
    }

    @inline(never)
    mutating func drawMasked(_ e: XMLElement, by target: XMLElement, _ space: CGAffineTransform, _ draw: (inout SVGBuilder) throws -> Void) throws {
        let previous = maskedElement, start = c.nodes.count
        maskedElement = e
        defer { maskedElement = previous }
        try draw(&self)
        maskedElement = nil
        try applyMask(target, from: start, space, mode: maskMode(e))
    }

    mutating func applyMask(_ target: XMLElement, from start: Int, _ space: CGAffineTransform, mode: String? = nil) throws {
        guard c.nodes.count > start else { return }
        steps += c.nodes.count - start
        let id = ObjectIdentifier(target)
        guard !expanding.contains(id) else { warn("a mask cycle is ignored", isLoss: false); return }
        guard useDepth < limits.maxUseDepth else { throw SVGError(message: "masks nested deeper than \(limits.maxUseDepth)") }
        guard abs(space.a * space.d - space.b * space.c) > 1e-12 else { return }
        let p = props(target), content = try leaves(from: start), back = space.inverted()
        let boxes = outlineBoxes(content, back)
        guard let first = boxes.first else { return }
        let box = boxes.dropFirst().reduce(first) { $0.union($1) }
        let isBoxed = p["maskUnits"] != "userSpaceOnUse", isContentBoxed = p["maskContentUnits"] == "objectBoundingBox"
        guard min(box.width, box.height) > max(box.width, box.height) * 1e-6 || !isBoxed && !isContentBoxed else {
            c.nodes.removeSubrange(start...)
            return
        }
        func side(_ name: SVGName, _ fallback: String, _ axis: Int, _ whole: CGFloat) -> CGFloat {
            guard isBoxed else { return CGFloat(length(p[name] ?? fallback, axis: axis) ?? length(fallback, axis: axis) ?? 0) }
            return CGFloat(SVGBuilder.boxFraction(p[name] ?? fallback) ?? SVGBuilder.boxFraction(fallback) ?? 0) * whole
        }
        let region = CGRect(x: side(.x, "-10%", 0, box.width) + (isBoxed ? box.minX : 0), y: side(.y, "-10%", 1, box.height) + (isBoxed ? box.minY : 0),
                            width: side(.width, "120%", 0, box.width), height: side(.height, "120%", 1, box.height))
        let toOuter = isContentBoxed ? CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY).concatenating(space) : space
        guard let shapes = try maskShapes(target, toOuter, isBoxed: isContentBoxed) else { warn("a mask with something that is ignored is left out"); return }
        let kind = mode ?? p["mask-type"].map(SVGBuilder.keyword)
        let value = SVGMaskValue(isAlpha: kind == "alpha", isLinear: interpolatesInLinearRGB(target))
        let isDrawn = region.width > 0 && region.height > 0 ? try cover(from: start, content, with: shapes, value, in: region, space) : false
        guard let isDrawn else { warn("a mask of anything but plain shapes is ignored"); return }
        guard isDrawn else { c.nodes.removeSubrange(start...); return }
        try clipContents(from: start, to: region, space)
        if let raw = p[.mask], let outer = maskReference(raw) {
            expanding.insert(id)
            useDepth += 1
            defer {
                expanding.remove(id)
                useDepth -= 1
            }
            try applyMask(outer, from: start, space, mode: maskMode(target))
        }
    }

    private func outlineBoxes(_ leaves: [SVGLeaf], _ transform: CGAffineTransform) -> [CGRect] {
        var boxes: [CGRect] = [], measured: (index: Int32, transform: CGAffineTransform)?
        for leaf in leaves {
            guard let window = leaf.clips.first(where: { patternWindows.contains($0.index) }) else {
                boxes.append(c.outlineBox(leaf.node, leaf.transform.concatenating(transform)))
                continue
            }
            if let measured, measured.index == window.index, measured.transform == window.transform { continue }
            measured = window
            boxes.append(c.outlineBox(c.clipNodes[Int(c.clips[Int(window.index)].start)], window.transform.concatenating(transform)))
        }
        return boxes
    }

    func contentBox(from start: Int) throws -> (outline: CGRect, painted: CGRect) {
        let content = try leaves(from: start)
        guard let first = outlineBoxes(Array(content.prefix(1)), .identity).first else { return (.zero, .zero) }
        let outline = outlineBoxes(content, .identity).reduce(first) { $0.union($1) }
        let edge = content.map { leaf -> CGFloat in
            guard !leaf.node.stroke.isNone else { return 0 }
            let scale = max(hypot(leaf.transform.a, leaf.transform.b), hypot(leaf.transform.c, leaf.transform.d))
            return CGFloat(leaf.node.strokeWidth) / 2 * scale
        }.max() ?? 0
        return (outline, outline.insetBy(dx: -edge, dy: -edge))
    }

    mutating func maskMode(_ e: XMLElement) -> String? {
        if e.attrs.others["mask-mode"] != nil { warn("mask-mode is only read from the style attribute") }
        guard e.attrs.others["mask-mode"] == nil, let modes = props(e)["mask-mode"]?.split(separator: ",").map({ SVGBuilder.keyword(String($0)) }),
              modes.allSatisfy({ ["alpha", "luminance", "match-source"].contains($0) }) else { return nil }
        return modes.first.flatMap { $0 == "match-source" ? nil : $0 }
    }

    private mutating func maskShapes(_ target: XMLElement, _ transform: CGAffineTransform, isBoxed: Bool) throws -> [SVGLeaf]? {
        let outer = (viewport, fontSize, contextPaints, markerContext, boxClipDepth), id = ObjectIdentifier(target), first = c.nodes.count
        expanding.insert(id)
        useDepth += 1
        defer {
            (viewport, fontSize, contextPaints, markerContext, boxClipDepth) = outer
            expanding.remove(id)
            useDepth -= 1
        }
        if isBoxed { viewport = CGSize(width: 1, height: 1) }
        (contextPaints, markerContext, boxClipDepth) = (nil, nil, 0)
        let style = inheritedStyle(target), before = losses
        for child in target.children { try element(child, style: style, pending: transform) }
        let shapes = try leaves(from: first)
        c.nodes.removeSubrange(first...)
        return losses == before ? shapes : nil
    }

    private func leaves(from start: Int) throws -> [SVGLeaf] {
        var groups: [(end: Int, transform: CGAffineTransform, opacity: Float, clips: [(index: Int32, transform: CGAffineTransform)], hasEffect: Bool)] = [], out: [SVGLeaf] = []
        for index in start..<c.nodes.count {
            while let last = groups.last, last.end <= index { groups.removeLast() }
            let node = c.nodes[index], transform = c.transform(node.transform).concatenating(groups.last?.transform ?? .identity)
            let opacity = node.opacity * (groups.last?.opacity ?? 1)
            var clips = groups.last?.clips ?? []
            if node.clip >= 0 { clips.append((node.clip, transform)) }
            guard !node.group || groups.count < limits.maxDepth else { throw SVGError(message: "drawing nested too deeply") }
            let hasEffect = node.effect >= 0 || groups.last?.hasEffect ?? false
            if node.group { groups.append((Int(node.end), transform, opacity, clips, hasEffect)) } else { out.append(SVGLeaf(node: node, index: index, transform: transform, opacity: opacity, clips: clips, hasEffect: hasEffect)) }
        }
        return out
    }

    private mutating func cover(from start: Int, _ content: [SVGLeaf], with shapes: [SVGLeaf], _ value: SVGMaskValue, in region: CGRect, _ space: CGAffineTransform) throws -> Bool? {
        var parts: [SVGLeaf] = [], holes: [VectorNode] = [], amount = 0.0
        for shape in shapes {
            guard shape.node.stroke.isNone, !shape.hasEffect, shape.clips.allSatisfy({ c.clips[Int($0.index)].userSpace }) else { return nil }
            let light: Double, opacity: Double
            switch shape.node.fill {
            case .none: continue
            case .current:
                guard value.isAlpha else { return nil }
                (light, opacity) = (1, 1)
            case let .color(color): (light, opacity) = (value.light(color), Double(color & 0xff) / 255)
            case let .gradient(index):
                guard shapes.count == 1 else { return nil }
                return try fade(from: start, content, along: c.gradients[Int(index)], of: shape, value)
            }
            let alpha = opacity * Double(shape.opacity * shape.node.fillOpacity), strength = light * alpha
            if alpha < 0.002 || strength < 0.002 && parts.isEmpty { continue }
            if strength < 0.002 {
                try spendVisit(16)
                steps += 1024
                guard alpha > 0.998, shape.clips.isEmpty, holes.count < limits.maxDepth / 4, let hole = hole(shape, in: region, space) else { return nil }
                holes.append(hole)
                continue
            }
            guard holes.isEmpty, parts.isEmpty || abs(strength - amount) < 0.002 && strength > 0.998 else { return nil }
            amount = strength
            parts.append(shape)
        }
        guard parts.count == 1 || parts.allSatisfy({ $0.clips.isEmpty }) else { return nil }
        guard !parts.isEmpty else { return false }
        try cut(from: start, to: parts, opacity: amount > 0.998 ? 1 : Float(amount))
        for hole in holes {
            try spend()
            var clip = VectorClip(), node = hole
            (clip.start, clip.end) = (Int32(c.clipNodes.count), Int32(c.clipNodes.count + 1))
            node.end = clip.end
            c.clipNodes.append(node)
            try wrap(from: start, clip: addClip(clip), opacity: 1)
        }
        return true
    }

    private mutating func hole(_ shape: SVGLeaf, in region: CGRect, _ space: CGAffineTransform) -> VectorNode? {
        let t = shape.transform
        guard shape.node.evenOdd || c.isSimple(shape.node), abs(t.a * t.d - t.b * t.c) > 1e-12 else { return nil }
        let around = region.insetBy(dx: -region.width, dy: -region.height), back = space.concatenating(t.inverted())
        let corners = [(around.minX, around.minY), (around.maxX, around.minY), (around.maxX, around.maxY), (around.minX, around.maxY)].map { CGPoint(x: $0.0, y: $0.1).applying(back) }
        var node = VectorNode()
        (node.verbStart, node.pointStart, node.evenOdd, node.transform) = (Int32(c.verbs.count), Int32(c.points.count), true, addTransform(t))
        c.verbs += [.move, .line, .line, .line, .close].map { (verb: VectorVerb) in verb.rawValue }
        c.points += corners.flatMap { [Float($0.x), Float($0.y)] }
        var count = 0
        c.steps(shape.node) { _, points in count += points.scalars.count }
        c.verbs += Array(c.verbs[Int(shape.node.verbStart)..<Int(shape.node.verbStart + shape.node.verbCount)])
        c.points += Array(c.points[Int(shape.node.pointStart)..<Int(shape.node.pointStart) + count])
        node.verbCount = Int32(c.verbs.count) - node.verbStart
        return node
    }

    private mutating func cut(from start: Int, to parts: [SVGLeaf], opacity: Float) throws {
        var clip = VectorClip()
        clip.start = Int32(c.clipNodes.count)
        for part in parts {
            try spend()
            var node = VectorNode()
            node.end = Int32(c.clipNodes.count + 1)
            node.transform = addTransform(part.transform)
            (node.verbStart, node.verbCount, node.pointStart, node.evenOdd) = (part.node.verbStart, part.node.verbCount, part.node.pointStart, part.node.evenOdd)
            c.clipNodes.append(node)
        }
        clip.end = Int32(c.clipNodes.count)
        try wrap(from: start, clip: addClip(clip), opacity: opacity)
        for (index, transform) in parts.count == 1 ? parts[0].clips : [] {
            var moved = c.clips[Int(index)]
            moved.transform = addTransform(c.transform(moved.transform).concatenating(transform))
            try wrap(from: start, clip: addClip(moved), opacity: 1)
        }
    }

    private mutating func wrap(from start: Int, clip: Int32, opacity: Float) throws {
        try spend()
        for index in start..<c.nodes.count { c.nodes[index].end += 1 }
        var group = VectorNode()
        group.group = true
        (group.end, group.clip, group.opacity) = (Int32(c.nodes.count + 1), clip, opacity)
        c.nodes.insert(group, at: start)
    }

    private mutating func fade(from start: Int, _ content: [SVGLeaf], along gradient: VectorGradient, of shape: SVGLeaf, _ value: SVGMaskValue) throws -> Bool? {
        guard content.count == 1, let drawn = content.first, !drawn.hasEffect, drawn.node.fill.isNone != drawn.node.stroke.isNone,
              case let .color(color) = drawn.node.fill.isNone ? drawn.node.stroke : drawn.node.fill,
              abs(drawn.transform.a * drawn.transform.d - drawn.transform.b * drawn.transform.c) > 1e-12 else { return nil }
        var faded = gradient, placement = c.transform(gradient.transform)
        if !gradient.userSpace {
            let box = c.outlineBox(shape.node, .identity)
            guard box.width > 0, box.height > 0 else { return false }
            placement = placement.concatenating(CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY))
        }
        placement = placement.concatenating(shape.transform).concatenating(drawn.transform.inverted())
        faded.userSpace = true
        faded.transform = addTransform(placement)
        guard faded.transform >= 0 || placement.isIdentity else { return nil }
        func middle(_ a: UInt32, _ b: UInt32) -> UInt32 {
            var mixed: UInt32 = 0
            for shift: UInt32 in [24, 16, 8, 0] {
                let sum = (a >> shift & 0xff) + (b >> shift & 0xff) + 1
                mixed |= (sum / 2) << shift
            }
            return mixed
        }
        func isStraight(_ a: UInt32, _ b: UInt32, _ middle: UInt32) -> Bool {
            let bend = value(a) + value(b) - 2 * value(middle)
            return abs(bend) <= 4.0 / 255
        }
        addStops(to: &faded, middle: middle, isStraight: isStraight)
        let strength = Double(color & 0xff) * Double(shape.opacity * shape.node.fillOpacity)
        faded.colors = faded.colors.map { stop in
            let alpha = (value(stop) * strength).rounded()
            return color & 0xffff_ff00 | UInt32(max(0, min(255, alpha)))
        }
        guard c.gradients.count < limits.maxGradients else { throw SVGError(message: "more than \(limits.maxGradients) gradients") }
        c.gradients.append(faded)
        let paint = VectorPaint.gradient(Int32(c.gradients.count - 1))
        if drawn.node.fill.isNone { c.nodes[drawn.index].stroke = paint } else { c.nodes[drawn.index].fill = paint }
        try cut(from: start, to: [shape], opacity: 1)
        return true
    }
}

extension VectorContent {
    func polygons(_ node: VectorNode, limit: Int) -> [[SIMD2<Double>]]? {
        var lines: [[SIMD2<Double>]] = [], count = 0
        steps(node) { verb, points in
            let steps = verb == .quad || verb == .cubic ? 8 : 1
            count += steps
            guard count <= limit else { return }
            let p = points.map { SIMD2($0.x, $0.y) }
            guard verb != .move else { lines.append(p); return }
            guard let from = lines.last?.last, let last = p.last else { return }
            for step in 1...steps {
                let t = Double(step) / 8
                switch verb {
                case .quad: lines[lines.count - 1].append(Self.point([from, p[0], last], at: t))
                case .cubic: lines[lines.count - 1].append(Self.point([from, p[0], p[1], last], at: t))
                default: lines[lines.count - 1].append(last)
                }
            }
        }
        return count <= limit ? lines : nil
    }

    func isSimple(_ node: VectorNode) -> Bool {
        guard let lines = polygons(node, limit: 256) else { return false }
        let boxes = lines.map { line in
            line.reduce(into: (low: line[0], high: line[0])) { box, point in
                box.low.replace(with: point, where: point .< box.low)
                box.high.replace(with: point, where: point .> box.high)
            }
        }
        for (i, a) in boxes.enumerated() {
            for b in boxes[(i + 1)...] where a.low.x < b.high.x && b.low.x < a.high.x && a.low.y < b.high.y && b.low.y < a.high.y { return false }
        }
        return lines.allSatisfy(isSimple)
    }

    private func isSimple(_ line: [SIMD2<Double>]) -> Bool {
        var corners: [SIMD2<Double>] = []
        for point in line where point != corners.last { corners.append(point) }
        while corners.count > 1, corners.first == corners.last { corners.removeLast() }
        guard corners.count > 3 else { return true }
        func side(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ p: SIMD2<Double>) -> Double {
            let along: SIMD2<Double> = b - a, to: SIMD2<Double> = p - a
            return along.x * to.y - along.y * to.x
        }
        for i in 0..<corners.count - 2 {
            for j in (i + 2)..<corners.count where i > 0 || j < corners.count - 1 {
                let (a, b, p, q) = (corners[i], corners[i + 1], corners[j], corners[(j + 1) % corners.count])
                if side(a, b, p) * side(a, b, q) <= 0, side(p, q, a) * side(p, q, b) <= 0 { return false }
            }
        }
        return true
    }
}
