import Foundation

public extension LoomPoint {
    @inlinable init(_ value: CGPoint) { self.init(x: value.x, y: value.y) }
    @inlinable var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

public extension LoomSize {
    @inlinable init(_ value: CGSize) { self.init(width: value.width, height: value.height) }
    @inlinable var cgSize: CGSize { CGSize(width: width, height: height) }
}

public extension LoomRect {
    @inlinable init(_ value: CGRect) { self.init(origin: LoomPoint(value.origin), size: LoomSize(value.size)) }
    @inlinable var cgRect: CGRect { CGRect(origin: origin.cgPoint, size: size.cgSize) }
}

#if !canImport(CoreGraphics)
public typealias CGAffineTransform = LoomTransform

public struct CGVector: Equatable, Hashable, Sendable {
    public var dx: CGFloat
    public var dy: CGFloat

    @inlinable public init() { self.init(dx: 0, dy: 0) }
    @inlinable public init(dx: CGFloat, dy: CGFloat) { (self.dx, self.dy) = (dx, dy) }
    @inlinable public init(dx: Int, dy: Int) { self.init(dx: CGFloat(dx), dy: CGFloat(dy)) }
    @inlinable public init(dx: Double, dy: Double) { self.init(dx: CGFloat(dx), dy: CGFloat(dy)) }

    public static let zero = CGVector()
}

public extension CGPoint {
    @inlinable func applying(_ t: LoomTransform) -> CGPoint {
        LoomPoint(self).applying(t).cgPoint
    }
}

public extension CGSize {
    @inlinable func applying(_ t: LoomTransform) -> CGSize {
        LoomSize(self).applying(t).cgSize
    }
}

public extension CGRect {
    @inlinable func applying(_ t: LoomTransform) -> CGRect {
        if t.isIdentity || isNull { return self }
        return LoomRect(self).applying(t).cgRect
    }
}
#endif
