import Foundation

public struct LoomViewTurn: Equatable {
    public let degrees: Double
    private let sine: CGFloat
    private let cosine: CGFloat

    public init?(_ degrees: CGFloat) {
        guard degrees.isFinite, degrees.truncatingRemainder(dividingBy: 360) != 0 else { return nil }
        self.degrees = Double(degrees)
        let quarters = degrees / 90
        if quarters == quarters.rounded() {
            let quarter = (Int(quarters.truncatingRemainder(dividingBy: 4)) + 4) % 4
            (sine, cosine) = ([0, 1, 0, -1][quarter], [1, 0, -1, 0][quarter])
        } else {
            (sine, cosine) = (sin(degrees * .pi / 180), cos(degrees * .pi / 180))
        }
    }

    public func apply(_ point: CGPoint, around center: CGPoint) -> CGPoint { turned(point, sine, around: center) }
    public func undo(_ point: CGPoint, around center: CGPoint) -> CGPoint { turned(point, -sine, around: center) }

    public func undo(_ rect: CGRect, around center: CGPoint) -> CGRect { rect.box { undo($0, around: center) } }

    package func transform(around center: CGPoint) -> CGAffineTransform {
        let origin = apply(.zero, around: center)
        return CGAffineTransform(a: cosine, b: sine, c: -sine, d: cosine, tx: origin.x, ty: origin.y)
    }

    private func turned(_ point: CGPoint, _ sine: CGFloat, around center: CGPoint) -> CGPoint {
        let across = point.x - center.x, down = point.y - center.y
        return CGPoint(x: center.x + across * cosine - down * sine, y: center.y + across * sine + down * cosine)
    }
}

package extension CGRect {
    func box(_ place: (CGPoint) -> CGPoint) -> CGRect {
        guard !isNull else { return self }
        let corners = [minX, maxX].flatMap { x in [minY, maxY].map { place(CGPoint(x: x, y: $0)) } }
        let across = corners.map(\.x).sorted(), down = corners.map(\.y).sorted()
        return CGRect(x: across[0], y: down[0], width: across[3] - across[0], height: down[3] - down[0])
    }
}
