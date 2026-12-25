import Foundation
import LoomCore

extension VectorContent {
    func fitsViewport(_ viewport: CGRect, at placement: Affine) -> Bool {
        func fits(_ from: Int, _ to: Int, at parent: Affine) -> Bool {
            var i = from
            while i < to {
                let node = nodes[i], at = affine(node.transform).then(parent)
                if node.group {
                    if !fits(i + 1, Int(node.end), at: at) { return false }
                    i = Int(node.end)
                    continue
                }
                if !node.fill.isNone || node.isStroked {
                    var bounds = pathBounds(node, at: at)
                    if !bounds.isNull {
                        if node.isStroked {
                            let reach = Double(node.strokeWidth) * max(4, Double(node.miter)) / 2
                            bounds = bounds.insetBy(dx: -reach * hypot(at.a, at.c), dy: -reach * hypot(at.b, at.d))
                        }
                        if !viewport.contains(bounds) { return false }
                    }
                }
                i += 1
            }
            return true
        }
        return fits(0, nodes.count, at: placement)
    }

    func pathBounds(_ n: VectorNode, at transform: Affine, moves: Bool = false) -> CGRect {
        pathBounds(n, at: transform.cg, moves: moves)
    }

    func coversClip(_ n: VectorNode, at transform: Affine, area: CGRect) -> Bool {
        guard transform.b == 0, transform.c == 0, n.verbCount == 5 else { return false }
        let start = Int(n.verbStart)
        let rect: [VectorVerb] = [.move, .line, .line, .line, .close]
        guard verbs[start..<(start + 5)].elementsEqual(rect.map(\.rawValue)) else { return false }
        let i = Int(n.pointStart)
        let horizontal = points[i + 1] == points[i + 3] && points[i + 5] == points[i + 7]
            && points[i] == points[i + 6] && points[i + 2] == points[i + 4]
        let vertical = points[i] == points[i + 2] && points[i + 4] == points[i + 6]
            && points[i + 1] == points[i + 7] && points[i + 3] == points[i + 5]
        guard horizontal || vertical, let frame = box(n) else { return false }
        return transform.bounds(frame).insetBy(dx: -0.01, dy: -0.01).contains(area)
    }

    func clipContains(_ area: CGRect, for index: Int, at target: Affine) -> Bool {
        guard nodes[index].clip >= 0 else { return true }
        let clip = clips[Int(nodes[index].clip)]
        guard let placed = placedClip(clip, for: index, at: target) else { return false }
        return clipNodes[Int(clip.start)..<Int(clip.end)].contains { outline in
            coversClip(outline, at: affine(outline.transform).then(placed.transform), area: area)
        }
    }

    func cutout(_ clip: VectorClip, _ area: CGRect, _ index: Int, at t: Affine, tinted: Bool) -> (shape: VectorNode, opacity: Double)? {
        guard clip.end - clip.start == 1 else { return nil }
        let outline = clipNodes[Int(clip.start)]
        guard outline.verbCount > 5 else { return nil }
        let n = nodes[index]
        var opacity = 1.0, painted: VectorNode?
        var stack: [(end: Int, at: Affine, opacity: Double)] = []
        var hidden = index
        for i in index..<(n.group ? Int(n.end) : index + 1) {
            let node = nodes[i]
            if clipsAll(node) { hidden = max(hidden, node.group ? Int(node.end) : i + 1) }
            while let last = stack.last, last.end <= i { stack.removeLast() }
            let at = i == index ? t : affine(node.transform).then(stack.last?.at ?? t)
            if i != index, i >= hidden, !clipContains(area, for: i, at: at) { return nil }
            let fade = i == index ? 1 : (stack.last?.opacity ?? 1) * Double(node.opacity)
            if node.group {
                if node.effect >= 0 { return nil }
                stack.append((Int(node.end), at, fade))
                continue
            }
            guard painted == nil, i >= hidden, node.stroke.isNone, !node.fill.isNone else { return nil }
            guard coversClip(node, at: at, area: area) else { return nil }
            painted = node
            opacity = fade
        }
        guard var painted else { return nil }
        if case let .gradient(index) = painted.fill,
           !tinted || gradients[Int(index)].colors.contains(where: { $0 & 0xff < 0xff }) { return nil }
        (painted.verbStart, painted.verbCount, painted.pointStart, painted.evenOdd) = (outline.verbStart, outline.verbCount, outline.pointStart, outline.evenOdd)
        painted.transform = outline.transform
        return (painted, opacity)
    }

    func placedClip(_ clip: VectorClip, for index: Int, at target: Affine) -> (area: CGRect, transform: Affine)? {
        guard let placed = unitTransform(userSpace: clip.userSpace, transform: clip.transform, box: { objectBounds(index) }) else { return nil }
        let placement = Affine(placed).then(target)
        var area = CGRect.null
        for outline in clipNodes[Int(clip.start)..<Int(clip.end)] {
            let at = affine(outline.transform).then(placement)
            if clip.userSpace {
                if let frame = box(outline) { area = area.union(at.bounds(frame)) }
            } else {
                area = area.union(pathBounds(outline, at: at))
            }
        }
        return area.isEmpty ? nil : (area, placement)
    }
}
