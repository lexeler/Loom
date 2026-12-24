import Foundation
import LoomCore
import LoomSIMD

enum PanelTexture3D {
    static let caps: [LoomTrust: Int] = [.untrusted: 8 << 20, .user: 32 << 20, .app: 64 << 20]

    static func shown(in scene: Scene3DModel) -> [Node3D] { scene.panels.filter { $0.panelMode == 1 && $0.shown } }

    static func world(_ node: Node3D, size: CGSize) -> M4 {
        let units = PanelPlacement.units(panelWidth: node.panelWidth, width: size.width)
        var world = node.world
        world.columns.0 *= Float(size.width) * units
        world.columns.1 *= Float(size.height) * units
        return world
    }

    static func bevel(_ node: Node3D, width: CGFloat) -> Float {
        guard node.panelBevel > 0 else { return 0 }
        return min(0.5, node.panelBevel / max(1e-6, Float(width) * PanelPlacement.units(panelWidth: node.panelWidth, width: width)))
    }
}

struct PanelBudget3D {
    static let longestSide: CGFloat = 16_384
    private static let bytesPerPixel: CGFloat = 8
    private static let scales: ClosedRange<CGFloat> = 0.25...8

    let scale: CGFloat
    private let cap: CGFloat
    private var left: CGFloat

    init(_ trust: LoomTrust, backing: CGFloat, sizes: [CGSize]) {
        cap = CGFloat(PanelTexture3D.caps[trust] ?? 8 << 20)
        left = cap + 1
        let bytes = sizes.reduce(0) { $0 + $1.width * $1.height } * Self.bytesPerPixel
        let full = backing.isFinite ? min(max(Self.scales.lowerBound, backing), Self.scales.upperBound) : 1
        scale = bytes * full * full > cap ? max(Self.scales.lowerBound, (cap / bytes).squareRoot()) : full
    }

    mutating func take(_ size: CGSize) -> (width: Int, height: Int)? {
        let width = (size.width * scale).rounded(.up), height = (size.height * scale).rounded(.up), bytes = size.width * size.height * scale * scale * Self.bytesPerPixel
        guard width >= 1, width <= Self.longestSide, height >= 1, height <= Self.longestSide, width * height * Self.bytesPerPixel <= cap, bytes <= left else { return nil }
        left -= bytes
        return (Int(width), Int(height))
    }
}

extension Scene3DModel {
    func panelOccluded(_ centre: F3, distance: Float, eye: F3) -> Bool {
        let offset = centre - eye
        let length = simd_length(offset)
        guard length > 1e-4, let hit = pick(origin: eye, direction: offset / length) else { return false }
        return simd_length(hit.point - eye) < distance - 0.02
    }
}
