import Foundation

struct VectorPaintAreas {
    private static let block = 32
    private var boxes: [CGRect] = []
    private var blocks: [Extent] = []
    private var indexed = true

    private struct Extent {
        var left, right, top, bottom: CGFloat

        init(_ r: CGRect) {
            (left, right, top, bottom) = (r.minX, r.maxX, r.minY, r.maxY)
        }

        var finite: Bool { left.isFinite && right.isFinite && top.isFinite && bottom.isFinite }

        func misses(_ b: Extent) -> Bool {
            right < b.left || left > b.right || bottom < b.top || top > b.bottom
        }

        mutating func include(_ b: Extent) {
            left = min(left, b.left); right = max(right, b.right)
            top = min(top, b.top); bottom = max(bottom, b.bottom)
        }
    }

    mutating func intersectsPreviousOrAppend(_ box: CGRect) -> Bool {
        if blocks.isEmpty || !indexed {
            if boxes.contains(where: box.intersects) { return true }
        } else {
            let extent = Extent(box)
            if !extent.finite {
                indexed = false
                if boxes.contains(where: box.intersects) { return true }
            } else {
                for (i, block) in blocks.enumerated() where !block.misses(extent) {
                    let start = i * Self.block
                    if boxes[start..<(start + Self.block)].contains(where: box.intersects) { return true }
                }
                let pending = boxes.count - boxes.count % Self.block
                if boxes[pending...].contains(where: box.intersects) { return true }
            }
        }
        boxes.append(box)
        if indexed && boxes.count.isMultiple(of: Self.block) { finishBlock() }
        return false
    }

    private mutating func finishBlock() {
        let start = boxes.count - Self.block
        var extent = Extent(boxes[start])
        guard extent.finite else { indexed = false; return }
        for r in boxes[(start + 1)...] {
            let b = Extent(r)
            guard b.finite else { indexed = false; return }
            extent.include(b)
        }
        blocks.append(extent)
    }
}
