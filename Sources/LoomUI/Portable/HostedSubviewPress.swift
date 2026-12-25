import LoomCore
import LoomGeometry

public protocol LoomInteractionSnapshotSource: AnyObject {
    var interactionSnapshot: LoomPixelImage? { get }
}

public struct LoomHostedSubviewPressRegion {
    public let rect: CGRect
    public let scale: CGFloat

    public init(rect: CGRect, scale: CGFloat) {
        self.rect = rect
        self.scale = scale
    }

    func transform(center: CGPoint, anchor: CGPoint) -> LoomTransform3D {
        let dx = center.x - anchor.x
        let dy = center.y - anchor.y
        return LoomTransform3D.identity
            .translatedBy(x: dx, y: dy, z: 0)
            .scaledBy(x: scale, y: scale, z: 1)
            .translatedBy(x: -dx, y: -dy, z: 0)
    }
}

struct LoomHostedSubviewPressModel {
    struct Change {
        let region: LoomHostedSubviewPressRegion
        let pressed: Bool
    }

    private var region: LoomHostedSubviewPressRegion?
    private var isPressed = false

    var isTracking: Bool { region != nil }

    mutating func begin(at point: CGPoint, in regions: [LoomHostedSubviewPressRegion]) -> [Change] {
        let ended = end()
        region = regions.first { $0.rect.contains(point) }
        return [ended, change(true)].compactMap { $0 }
    }

    mutating func move(to point: CGPoint) -> Change? {
        region.flatMap { change($0.rect.contains(point)) }
    }

    mutating func end() -> Change? {
        defer { region = nil }
        return change(false)
    }

    private mutating func change(_ pressed: Bool) -> Change? {
        guard let region, pressed != isPressed else { return nil }
        isPressed = pressed
        return Change(region: region, pressed: pressed)
    }
}
