import Foundation

public struct MetalGlassVibrant {
    public var matrix: [Double]
    public var clamp: Double = 1
    public var opacity: Double = 1
    public var shape: (CGRect, Double)?
    public var mask: CGRect?
    public var clip: (CGRect, Double)?
    public var knock: (CGRect, Double)?
    public var boxShadow: (CGPoint, Double)?
    public var shadowBaseSide: Double?
    public var offscreen8 = false
    public var glow = false
    public var direct = false
    public var floors = false

    public static let glowShadowExtent = 1.8972
    public static let glowShadowExtentBias = 0.635
    public static let glowDitherScale = 2.0 / 255
    public static let cloneClipInset = (1 - 0.5.squareRoot()) * 1.52866

    public init(matrix: [Double], clamp: Double = 1, opacity: Double = 1, shape: (CGRect, Double)? = nil, mask: CGRect? = nil,
                clip: (CGRect, Double)? = nil, knock: (CGRect, Double)? = nil, boxShadow: (CGPoint, Double)? = nil,
                shadowBaseSide: Double? = nil, offscreen8: Bool = false, glow: Bool = false, direct: Bool = false, floors: Bool = false) {
        self.matrix = matrix
        self.clamp = clamp
        self.opacity = opacity
        self.shape = shape
        self.mask = mask
        self.clip = clip
        self.knock = knock
        self.boxShadow = boxShadow
        self.shadowBaseSide = shadowBaseSide
        self.offscreen8 = offscreen8
        self.glow = glow
        self.direct = direct
        self.floors = floors
    }

    public static func cloneNeedsOffscreen(_ box: CGRect, lens: CGRect, radius: Double) -> Bool {
        guard box.intersects(lens) else { return false }
        let inset = CGFloat(cloneClipInset * radius)
        let inner = lens.insetBy(dx: inset, dy: inset)
        return box.minX < inner.minX || box.minY < inner.minY || box.maxX > inner.maxX || box.maxY > inner.maxY
    }

    public static func offset(_ o: Double) -> [Double] { [1, 0, 0, 0, o, 0, 1, 0, 0, o, 0, 0, 1, 0, o, 0, 0, 0, 1, 0] }

    public static func layerOpacity(_ o: Double) -> Double {
        let value = Double(Float((o * 255).rounded() / 255))
        guard value.isFinite, value != 0 else { return value }
        let step = Double(sign: .plus, exponent: value.exponent - 10, significand: 1)
        return (value / step).rounded(.toNearestOrEven) * step
    }

    public var shadowTable: Int? {
        guard boxShadow != nil, let base = shadowBaseSide, base > 0 else { return nil }
        return MetalGlassGlowTables.shadows.firstIndex(where: { abs($0.baseSide - base) < 1e-6 })
    }

    public func parameters(canvas: CGSize, scale: Double, gamma: Double) -> [Float] {
        var p = [Float](repeating: 0, count: 76)
        for k in 0..<20 { p[k] = Float(matrix[k]) }
        p[20] = Float(clamp > 0 ? pow(clamp, 1 / gamma) : 0)
        p[21] = Float(glow ? Self.layerOpacity(opacity) : opacity)
        p[22] = Float(scale)
        func put(_ i: Int, _ r: CGRect) {
            p[i] = Float(r.minX)
            p[i + 1] = Float(r.minY)
            p[i + 2] = Float(r.width)
            p[i + 3] = Float(r.height)
        }
        if let (r, rad) = shape {
            put(24, r)
            p[28] = Float(rad)
            p[29] = 1
        }
        if let r = mask {
            put(32, r)
            p[36] = 1
        }
        if let (r, rad) = clip {
            put(40, r)
            p[44] = Float(rad)
            p[45] = 1
        }
        if let (r, rad) = knock {
            put(48, r)
            p[52] = Float(rad)
            p[53] = 1
        }
        if let (c, side) = boxShadow {
            let g = MetalGlassPress.littleGlowShadow(side: side)
            p[56] = 1
            p[57] = Float(c.x)
            p[58] = Float(c.y)
            p[59] = Float(side / 2)
            p[60] = Float(g.sigma)
            p[61] = Float(g.amplitude)
            if let base = shadowBaseSide, base > 0 {
                let pitch = pow(2, (log2(base / 2 / 8)).rounded(.up))
                p[70] = Float(pitch * side / base)
                if let k = shadowTable { p[73] = Float(k + 1) }
            }
        }
        if offscreen8 { p[62] = 1 }
        if floors { p[74] = 1 }
        p[46] = 1
        p[47] = 1
        if glow {
            p[69] = direct ? 2 : 1
            p[71] = Float(Self.glowDitherScale)
        }
        if glow, direct, boxShadow != nil {
            let hpx = (canvas.height * scale).rounded()
            p[63] = 1
            p[66] = Float((canvas.width * scale).rounded())
            p[67] = Float(hpx)
            p[68] = Float(hpx)
        } else if glow, let (c, side) = boxShadow, let (clip, _) = clip {
            let hpx = (canvas.height * scale).rounded()
            let e = Self.glowShadowExtent * side + Self.glowShadowExtentBias
            let x0 = max((clip.minX * scale).rounded(.down) - 1, ((c.x - e) * scale).rounded(.down))
            let x1 = min((clip.maxX * scale).rounded(.up) + 1, ((c.x + e) * scale).rounded(.up))
            let yd0 = max((clip.minY * scale).rounded(.down) - 1, ((c.y - e) * scale).rounded(.down))
            let yd1 = min((clip.maxY * scale).rounded(.up) + 1, ((c.y + e) * scale).rounded(.up))
            p[63] = 1
            p[64] = Float(x0)
            p[65] = Float(hpx - yd1)
            p[66] = Float(x1)
            p[67] = Float(hpx - yd0)
            p[68] = Float(hpx)
        }
        if glow && !direct { p[47] = 2 }
        return p
    }

    public static let visibleGlow = 1e-4

    public static func glows(_ g: MetalGlassPress.State, shape pr: CGRect, map: (CGPoint) -> CGPoint, scale fs: Double, radius: Double? = nil,
                             dark: Bool = false) -> [MetalGlassVibrant] {
        let r = radius ?? Double(pr.height) / 2
        let platter = radius == nil
        var out: [MetalGlassVibrant] = []
        if g.bigGlowOpacity > visibleGlow {
            out.append(MetalGlassVibrant(matrix: MetalGlassPress.bigGlowMatrix, clamp: g.glowLimit, opacity: g.bigGlowOpacity,
                                         shape: platter ? nil : (pr, r), clip: platter ? (pr, r) : nil, glow: true))
        }
        if g.glowOpacity > visibleGlow {
            let gc = map(g.glowCenter)
            let side = g.glowSize * fs
            out.append(MetalGlassVibrant(matrix: g.glowIsWhite ? MetalGlassPress.whiteGlowMatrix : MetalGlassPress.littleGlowMatrix(dark: dark), clamp: g.glowLimit, opacity: g.glowOpacity,
                                         clip: (pr, r), boxShadow: (gc, side), shadowBaseSide: g.glowBaseSize, glow: true, direct: fs == 1))
        }
        return out
    }
}
