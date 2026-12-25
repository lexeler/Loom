import Foundation
import LoomCore
import LoomGeometry

protocol AutomationSnapshotLayer: AnyObject {
    associatedtype Related
    var sublayers: [Related]? { get set }
    var zPosition: CGFloat { get }
}

enum AutomationSnapshotPlan {
    static func withOrderedLayers<Layer: AutomationSnapshotLayer>(
        _ root: Layer, withoutActions: (() -> Void) -> Void, draw: () -> Void
    ) where Layer.Related == Layer {
        var changed: [(Layer, [Layer])] = []
        func visit(_ layer: Layer) {
            guard let children = layer.sublayers else { return }
            children.forEach(visit)
            guard children.count > 1 else { return }
            let ordered = LoomLayerSnapshotPlan.ordered(children, depth: \.zPosition)
            guard !ordered.elementsEqual(children, by: ===) else { return }
            changed.append((layer, children))
            withoutActions { layer.sublayers = ordered }
        }
        visit(root)
        draw()
        guard !changed.isEmpty else { return }
        withoutActions {
            for (layer, children) in changed { layer.sublayers = children }
        }
    }

    static func viewPixels(size: CGSize, scale: CGFloat) -> (width: Int, height: Int, scale: CGFloat)? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, scale.isFinite, scale > 0 else { return nil }
        let side = CGFloat(LoomRuntimeLimits.bitmapSide), pixels = CGFloat(LoomRuntimeLimits.bitmapPixels)
        let fitted = min(scale, side / size.width, side / size.height, (pixels / (size.width * size.height)).squareRoot())
        return LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: fitted, rounding: .down).map { ($0.width, $0.height, fitted) }
    }
}
