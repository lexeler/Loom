import Foundation

public struct LoomCornerGeometry: Equatable {
    public let topLeading: CGFloat
    public let topTrailing: CGFloat
    public let bottomLeading: CGFloat
    public let bottomTrailing: CGFloat

    public init(topLeading: CGFloat, topTrailing: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat) {
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
    }

    public init?(_ value: Value, fallback: CGFloat) {
        guard case let .record(fields) = value else { return nil }
        let all = fields["all"]?.asDouble.map { CGFloat($0) } ?? fallback
        func radius(_ name: String) -> CGFloat {
            max(0, fields[name]?.asDouble.map { CGFloat($0) } ?? all)
        }
        self.init(topLeading: radius("topLeading"), topTrailing: radius("topTrailing"),
                  bottomLeading: radius("bottomLeading"), bottomTrailing: radius("bottomTrailing"))
    }

    public static let wholeMask: UInt = 15

    public var mask: UInt {
        (topLeading > 0 ? 1 : 0) | (topTrailing > 0 ? 2 : 0) | (bottomLeading > 0 ? 4 : 0) | (bottomTrailing > 0 ? 8 : 0)
    }

    public func fitted(to size: CGSize, inset: CGFloat = 0, proportional: Bool = false) -> LoomCornerGeometry {
        let limit = min(size.width, size.height) / 2
        func radius(_ value: CGFloat) -> CGFloat {
            max(0, proportional ? value - inset : min(value - inset, limit))
        }
        let tl = radius(topLeading), tr = radius(topTrailing)
        let bl = radius(bottomLeading), br = radius(bottomTrailing)
        func scale(_ side: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
            a + b > side ? max(0, side) / (a + b) : 1
        }
        let factor = proportional ? min(scale(size.width, tl, tr), scale(size.width, bl, br),
                                        scale(size.height, tl, bl), scale(size.height, tr, br)) : 1
        return LoomCornerGeometry(topLeading: tl * factor, topTrailing: tr * factor,
                                  bottomLeading: bl * factor, bottomTrailing: br * factor)
    }

    public var uniform: CGFloat? {
        var value: CGFloat = 0
        for radius in [topLeading, topTrailing, bottomLeading, bottomTrailing] where radius > 0 {
            if value > 0 && radius != value { return nil }
            value = radius
        }
        return value
    }
}
