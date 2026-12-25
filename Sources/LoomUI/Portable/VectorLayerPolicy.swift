import LoomCore

struct VectorLayerPolicy {
    static let budget = 24

    var layerable = true
    private(set) var cost = 0
    private(set) var gradientPaint = false

    init(_ content: VectorContent) {
        if !content.effects.isEmpty { layerable = false }
        for clip in content.clips where !clip.userSpace { layerable = false }
        for g in content.gradients {
            if g.spread != 0 { layerable = false }
            if g.radial, g.coords[0] != g.coords[3] || g.coords[1] != g.coords[4] || g.coords[5] != 0 { layerable = false }
        }
        for n in content.nodes {
            if n.group {
                cost += (n.opacity < 1 || n.clip >= 0 ? 1 : 0) + (n.clip >= 0 ? 1 : 0)
                continue
            }
            for p in [n.fill, n.stroke] {
                switch p {
                case .none: break
                case .gradient: cost += 3; gradientPaint = true
                default: cost += 1
                }
            }
            if n.clip >= 0 { cost += 2 }
        }
    }

    func usesLayers(_ style: ElementStyle) -> Bool {
        let forced: Bool? = style.rasterize == .null ? nil : style.rasterize.isTruthy
        return layerable && (forced == false || (forced == nil && (LoomStrokeOverride(style) != nil || (cost <= Self.budget && !gradientPaint))))
    }

    static func strokeStyle(_ style: ElementStyle) -> String {
        LoomStrokeOverride(style) == nil ? "" : "\(style.lineCap)|\(style.lineJoin)|\(style.dash)"
    }
}

struct VectorDrawnState<Key: Equatable> {
    private(set) var key: Key?
    private(set) var strokeStyle = ""

    init(key: Key? = nil, strokeStyle: String = "") {
        self.key = key
        self.strokeStyle = strokeStyle
    }

    func rebuildsLayers(for key: Key, strokeStyle: String, shown: Bool, resized: Bool) -> Bool {
        resized || self.key != key || !shown || self.strokeStyle != strokeStyle
    }

    func redrawsBitmap(for key: Key, shown: Bool) -> Bool {
        self.key != key || !shown
    }

    mutating func showLayers(for key: Key, strokeStyle: String) {
        self.key = key
        self.strokeStyle = strokeStyle
    }

    mutating func showBitmap(for key: Key) {
        self.key = key
    }
}
