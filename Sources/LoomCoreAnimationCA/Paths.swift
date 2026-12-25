import Foundation
import LoomCore

public struct LoomCornerRadii: Hashable {
    public var topLeading: CGFloat = 0, topTrailing: CGFloat = 0, bottomLeading: CGFloat = 0, bottomTrailing: CGFloat = 0
    public var continuous = false
    public var drawn = false
    public var masked = false
    public var clampsToBounds = true

    public init() {}

    public init?(_ v: Value, fallback: CGFloat) {
        guard case let .record(r) = v, let corners = LoomCornerGeometry(v, fallback: fallback) else { return nil }
        continuous = r["curve"]?.text == "continuous"
        drawn = r["curve"]?.text == "drawn"
        masked = r["curve"]?.text == "path"
        clampsToBounds = r["clamp"] != .bool(false)
        topLeading = corners.topLeading
        topTrailing = corners.topTrailing
        bottomLeading = corners.bottomLeading
        bottomTrailing = corners.bottomTrailing
    }

    private var geometry: LoomCornerGeometry { LoomCornerGeometry(topLeading: topLeading, topTrailing: topTrailing, bottomLeading: bottomLeading, bottomTrailing: bottomTrailing) }
    func fitted(to size: CGSize, inset: CGFloat) -> LoomCornerGeometry { geometry.fitted(to: size, inset: inset, proportional: masked) }
    public var uniform: CGFloat? { geometry.uniform }
}
