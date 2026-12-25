import Foundation
import LoomCore
import LoomGeometry

struct VectorStrokeStyle {
    let width: CGFloat
    let miterLimit: CGFloat
    let dash: [NSNumber]?
    let dashPhase: CGFloat

    init?(_ node: VectorNode, in content: VectorContent, transform: CGAffineTransform, dash: [NSNumber]?, dashPhase: CGFloat) {
        guard let scale = LoomVectorGeometry.uniformScale(transform) else { return nil }
        width = CGFloat(node.strokeWidth) * scale
        miterLimit = CGFloat(node.miter)
        if let dash {
            self.dash = dash
            self.dashPhase = dashPhase
        } else if node.dashCount > 0 {
            self.dash = content.dashes[Int(node.dashStart)..<Int(node.dashStart + node.dashCount)].map { NSNumber(value: Double(CGFloat($0) * scale)) }
            self.dashPhase = CGFloat(node.dashOffset) * scale
        } else {
            self.dash = nil
            self.dashPhase = 0
        }
    }

    func reach(mitered: Bool) -> CGFloat {
        CGFloat(LoomVectorGeometry.strokeReach(width: Double(width), miterLimit: Double(miterLimit), mitered: mitered))
    }
}

struct VectorInk {
    private var area = CGRect.null

    mutating func add(fill outline: CGRect) {
        area = area.union(outline)
    }

    mutating func add(stroke outline: CGRect, reach: CGFloat) {
        area = area.union(outline.insetBy(dx: -reach, dy: -reach))
    }

    func overflows(_ bounds: CGRect) -> Bool {
        !bounds.insetBy(dx: -0.01, dy: -0.01).contains(area)
    }
}
