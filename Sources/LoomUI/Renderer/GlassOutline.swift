import Foundation
import LoomCore

struct GlassPath: Equatable {
    var steps: [MetalGlassPathSDF.Step]
    var box: CGRect

    init?(_ content: VectorContent, _ node: VectorNode, into rect: CGRect, frame: PathFrame? = nil) {
        guard let fitted = GlassOutlineGeometry.fit(content, node, into: rect, frame: frame.map { ($0.content, $0.node) }) else { return nil }
        steps = fitted.steps
        box = fitted.box
    }

    func outline(rect: CGRect, origin: CGPoint, scale: Double) -> GlassProgramOutline {
        GlassOutlineGeometry.outline(steps: steps, box: box, rect: rect, origin: origin, scale: scale)
    }

    static func coverage(_ rings: [[(x: Double, y: Double)]], rect: CGRect, scale: Double, width: Int, height: Int) -> [UInt8]? {
        GlassOutlineGeometry.coverage(rings, rect: rect, scale: scale, width: width, height: height)
    }
}
