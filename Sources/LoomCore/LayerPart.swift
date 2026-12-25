import Foundation

public struct LoomLayerPart: Equatable, Sendable {
    public let bounds: CGRect
    public let position: CGPoint

    private init(bounds: CGRect, position: CGPoint) { (self.bounds, self.position) = (bounds, position) }

    public init(showing part: CGRect, of whole: CGRect, anchor: CGPoint) {
        var missing = CGRect(origin: CGPoint(x: part.origin.x - whole.origin.x, y: part.origin.y - whole.origin.y), size: .zero)
        missing.size = CGSize(width: part.size.width - whole.size.width, height: part.size.height - whole.size.height)
        self.init(bounds: missing, position: CGPoint(x: missing.origin.x + anchor.x * missing.size.width, y: missing.origin.y + anchor.y * missing.size.height))
    }

    public var across: LoomLayerPart {
        var bounds = CGRect(origin: CGPoint(x: self.bounds.origin.x, y: 0), size: .zero)
        bounds.size.width = self.bounds.size.width
        return LoomLayerPart(bounds: bounds, position: CGPoint(x: position.x, y: 0))
    }

    public var down: LoomLayerPart {
        var bounds = CGRect(origin: CGPoint(x: 0, y: self.bounds.origin.y), size: .zero)
        bounds.size.height = self.bounds.size.height
        return LoomLayerPart(bounds: bounds, position: CGPoint(x: 0, y: position.y))
    }

    public static func offset(centering frame: CGRect, on point: CGPoint, scale: CGFloat, anchor: CGPoint) -> CGPoint {
        CGPoint(x: point.x - frame.midX + (1 - scale) * (0.5 - anchor.x) * frame.width, y: point.y - frame.midY + (1 - scale) * (0.5 - anchor.y) * frame.height)
    }
}
