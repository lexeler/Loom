import Foundation

public struct LoomFieldLine: Equatable {
    public static let minimumHeight: CGFloat = 28
    public static let inset: CGFloat = 6

    public let baseline: CGFloat
    public let height: CGFloat
    public let advance: CGFloat

    public var rounding: CGFloat { height - advance }

    public init(ascent: CGFloat, descent: CGFloat) {
        baseline = ascent.rounded()
        height = ceil(baseline + descent)
        advance = baseline + descent.rounded()
    }

    public static func fieldHeight(lines: Int, advance: CGFloat) -> CGFloat { max(minimumHeight, ceil(CGFloat(lines) * advance) + 2 * inset) }
}
