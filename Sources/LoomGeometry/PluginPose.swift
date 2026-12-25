import Foundation

public struct LoomPluginPose: Equatable {
    public var transform: CGAffineTransform?
    public var ownsTransform: Bool
    public var hit: CGAffineTransform?
    public var ownsHit: Bool

    public init(transform: CGAffineTransform? = nil, ownsTransform: Bool = false, hit: CGAffineTransform? = nil, ownsHit: Bool = false) {
        (self.transform, self.ownsTransform, self.hit, self.ownsHit) = (transform.flatMap { $0.isFiniteTransform ? $0 : nil }, ownsTransform, hit.flatMap { $0.isFiniteTransform ? $0 : nil }, ownsHit)
    }

    public var forHits: (transform: CGAffineTransform, owns: Bool)? {
        if let hit { return (hit, ownsHit) }
        return transform.map { ($0, ownsTransform) }
    }
}

extension CGAffineTransform {
    var isFiniteTransform: Bool { [a, b, c, d, tx, ty].allSatisfy(\.isFinite) }
}
