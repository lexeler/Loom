import Foundation

public struct SpoilerDustRecipe: Equatable {
    package enum Behavior: Equatable {
        case finger
        case wanderer(index: Int)
        case life(keyPath: String, values: [Double], locations: [Double]?, additive: Bool)
    }

    package static let wandererFalloff = 20
    public static let wandererRadius = 35
    package static let wandererStiffness = 5
    package static let fingerStiffness = 4.0
    private static let growth = 0.05

    public let lifetime: Float
    public let velocityRange: CGFloat
    package let mass: Double
    package let massRange: Double
    package let behaviors: [Behavior]

    public var growthDuration: Double { Double(lifetime) * Self.growth }
    package var hasFinger: Bool { behaviors.contains(.finger) }

    public static let text = SpoilerDustRecipe(lifetime: 1, velocityRange: 20, mass: 3, massRange: 2, behaviors: [.finger, twinkle(times: 1)])
    public static let movingMedia = media([.wanderer(index: 0), .wanderer(index: 1), .finger])
    public static let stationaryMedia = media([])

    private static func media(_ attractors: [Behavior]) -> SpoilerDustRecipe {
        SpoilerDustRecipe(lifetime: 8, velocityRange: 0, mass: 1, massRange: 0.01, behaviors: attractors + [
            twinkle(times: 8),
            .life(keyPath: "scale", values: [0, 0.5], locations: [0, growth], additive: false),
        ])
    }

    private static func twinkle(times: Int) -> Behavior {
        .life(keyPath: "color.alpha", values: Array(repeating: [0, 0.25, 0.5, 0.75, 1].map(SpoilerDustPlan.twinkle), count: times).flatMap { $0 }, locations: nil, additive: true)
    }
}

public struct MediaDustLayout: Equatable {
    package static let outset: CGFloat = 20

    public let frame: CGRect
    public let density: Double
    package var center: CGPoint { CGPoint(x: frame.width / 2, y: frame.height / 2) }

    public init(_ bounds: CGRect, moving: Bool) {
        let outset = moving ? Self.outset : 0
        frame = bounds.insetBy(dx: -outset, dy: -outset)
        density = moving ? 0.02 : 0.016
    }
}

package struct MediaDustHoles {
    package struct Hole: Equatable {
        package let rect: CGRect
        package let radius: CGFloat

        package init(_ rect: CGRect, radius: CGFloat) {
            self.rect = rect
            self.radius = radius
        }
    }

    private var size: CGSize?
    private var asked: [Hole] = []

    package init() {}

    package mutating func invalidate() { size = nil }

    package mutating func cut(_ holes: [Hole], in size: CGSize) -> [Hole]? {
        guard self.size != size || asked != holes else { return nil }
        self.size = size
        asked = holes
        return holes.filter { $0.rect.width > 0 && $0.rect.height > 0 }.map { hole in
            Hole(hole.rect.offsetBy(dx: MediaDustLayout.outset, dy: MediaDustLayout.outset), radius: min(hole.radius, hole.rect.width / 2, hole.rect.height / 2))
        }
    }
}

extension LoomPendingSweep {
    package struct Track: Equatable {
        package let bounds: CGRect
        package let position: CGPoint
        package let stops: [Double]
        package let travel: CGFloat
    }

    package func track(over host: CGRect) -> Track {
        let band = max(1, self.band)
        let travel = host.width + band
        let width = host.width + 2 * travel
        let dip = width > 0 ? Double(band / 2 / width) : 0
        return Track(bounds: CGRect(x: 0, y: 0, width: width, height: host.height),
                     position: CGPoint(x: host.minX - band / 2, y: host.minY + host.height / 2),
                     stops: [0.5 - dip, 0.5, 0.5 + dip], travel: travel)
    }
}
