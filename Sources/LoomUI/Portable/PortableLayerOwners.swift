#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public extension LoomHostLayer {
    var owningHost: LoomHost? { (self as? SimpleLayer)?.owner }
}

public extension LoomView {
    func layer(of element: Element) -> SimpleLayer? {
        mountedLayers.first { $0.element === element && $0.isCurrent }?.view.hosted ?? nativeView(for: element)?.layer
    }
}

public extension SimpleLayer {
    func convert(_ rect: CGRect, to layer: SimpleLayer?) -> CGRect {
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)].map { convert($0, to: layer) }
        return CGRect(x: min(corners[0].x, corners[1].x), y: min(corners[0].y, corners[1].y), width: rect.width, height: rect.height)
    }

    func convert(_ rect: CGRect, from layer: SimpleLayer?) -> CGRect {
        if let layer { return layer.convert(rect, to: self) }
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)].map { convert($0, from: nil) }
        return CGRect(x: min(corners[0].x, corners[1].x), y: min(corners[0].y, corners[1].y), width: rect.width, height: rect.height)
    }
}

extension CGPoint {
    func moved(by offset: CGPoint) -> CGPoint { CGPoint(x: x + offset.x, y: y + offset.y) }
}

extension SimpleLayer {
    fileprivate var owner: LoomHostView? {
        guard let keeper else { return superlayer?.owner }
        guard hostedMount != nil, let view = keeper.superview else { return hostedMount == nil ? keeper : nil }
        guard let document = (view as? LoomView)?.documentLayer else { return view }
        return document.owner
    }

    func gap(to layer: SimpleLayer) -> CGPoint {
        guard let own = ground, let other = layer.ground else { return .zero }
        return CGPoint(x: own.x - other.x, y: own.y - other.y)
    }

    private var ground: CGPoint? {
        guard let keeper else { return superlayer?.ground }
        let start = (self is LoomViewLayer ? keeper.superview : keeper)?.convert(CGPoint.zero, to: nil) ?? .zero
        let outermost = sequence(first: keeper) { $0.superview }.reduce(keeper) { $1 }
        guard let document = (outermost as? LoomView)?.documentLayer else { return start }
        let origin = document.origin, ground = document.ground ?? .zero
        return CGPoint(x: start.x + origin.x + ground.x, y: start.y + origin.y + ground.y)
    }
}
#endif
