#if LOOM_PORTABLE
import Foundation

public struct CACornerMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let layerMinXMinYCorner = CACornerMask(rawValue: 1)
    public static let layerMaxXMinYCorner = CACornerMask(rawValue: 2)
    public static let layerMinXMaxYCorner = CACornerMask(rawValue: 4)
    public static let layerMaxXMaxYCorner = CACornerMask(rawValue: 8)
    public static let all: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

    public func radii(_ radius: CGFloat) -> (topLeft: CGFloat, topRight: CGFloat, bottomRight: CGFloat, bottomLeft: CGFloat) {
        (contains(.layerMinXMinYCorner) ? radius : 0, contains(.layerMaxXMinYCorner) ? radius : 0,
         contains(.layerMaxXMaxYCorner) ? radius : 0, contains(.layerMinXMaxYCorner) ? radius : 0)
    }
}
#endif
