import Foundation
import LoomSIMD

public final class PanelPicture3D {
    private static let maxSide = 1 << 22

    public let width: Int
    public let height: Int
    let texels: [SIMD4<UInt8>]
    private let extent: SIMD2<Float>

    public init?(width: Int, height: Int, extent: CGSize, texels: [SIMD4<UInt8>]) {
        guard width > 0, height > 0, max(width, height) <= Self.maxSide, texels.count == width * height else { return nil }
        (self.width, self.height, self.texels) = (width, height, texels)
        self.extent = SIMD2(Float(extent.width), Float(extent.height))
    }

    @inline(__always)
    private func texel(_ i: Int) -> F4 {
        let texel = texels[i]
        return F4(Float(texel.x), Float(texel.y), Float(texel.z), Float(texel.w))
    }

    @inline(__always)
    func sample(_ uv: RasterPoint3D, seen: SIMDMask<SIMD4<Int32>>) -> (color: RasterQuad3D, alpha: F4) {
        let known = seen .& (uv.x - uv.x .== 0) .& (uv.y - uv.y .== 0), last = SIMD2(Float(width - 1), Float(height - 1))
        let x = (uv.x * extent.x - 0.5).within(last.x), y = (uv.y * extent.y - 0.5).within(last.y)
        let left = x.wholeBelow, top = y.wholeBelow, right = (left + 1).atMost(last.x), bottom = (top + 1).atMost(last.y)
        let across = x - left, down = y - top, x0 = left.smallInteger, x1 = right.smallInteger, y0 = top.smallInteger, y1 = bottom.smallInteger
        @inline(__always)
        func color(_ i: Int) -> F4 {
            guard known[i] else { return .zero }
            let upper = Int(y0[i]) &* width, lower = Int(y1[i]) &* width, x0 = Int(x0[i]), x1 = Int(x1[i]), share = across[i], rest = 1 - share
            return (texel(upper &+ x0) * rest + texel(upper &+ x1) * share) * (1 - down[i]) + (texel(lower &+ x0) * rest + texel(lower &+ x1) * share) * down[i]
        }
        let a = color(0), b = color(1), c = color(2), d = color(3)
        return (RasterQuad3D(F4(a.x, b.x, c.x, d.x) / 255, F4(a.y, b.y, c.y, d.y) / 255, F4(a.z, b.z, c.z, d.z) / 255), F4(a.w, b.w, c.w, d.w) / 255)
    }
}

struct PanelQuad3D {
    let node: Node3D
    let world: M4
    let bevel: Float
    let picture: PanelPicture3D

    var isLit: Bool { node.material != RasterSurface3D.unlit }
}

struct PanelBend3D {
    static let quarter = Float.pi / 2
    static let steps: Float = 20
    static let sharedEdge: Float = 0.008
    static let facing: Float = 0.0005

    let sides: (F3, F3, F3)
    let centre: F3
    let core: F3
    let radius: Float
    private let extent: SIMD2<Float>
    private let flat: SIMD2<Float>

    init(_ world: M4, bevel: Float) {
        func side(_ column: F4) -> (F3, Float) {
            let v = F3(column.x, column.y, column.z), length = max(simd_length(v), 1e-6)
            return (v / length, length)
        }
        let (x, w) = side(world.columns.0), (y, h) = side(world.columns.1), (z, _) = side(world.columns.2)
        let depth = w * 0.5
        radius = min(bevel * w, min(w, h) * 0.5)
        sides = (x, y, z)
        extent = SIMD2(w, h)
        let inner = SIMD2(w * 0.5 - radius, h * 0.5 - radius)
        flat = inner / (inner + radius * Self.quarter)
        core = F3(inner.x, inner.y, depth - radius)
        centre = F3(world.columns.3.x, world.columns.3.y, world.columns.3.z) - z * depth
    }

    private static func stops(_ flat: Float) -> [Float] {
        let count = max(2, Int((steps * (1 - flat)).rounded(.up)))
        let half = (0...count).map { flat + (1 - flat) * Float($0) / Float(count) }
        return half.reversed().map { -$0 } + (flat > 0 ? half : Array(half.dropFirst()))
    }

    private func reach(_ at: Float, _ flat: Float, _ inner: Float) -> (run: Float, out: Float) {
        let share = min(abs(at), 1)
        guard share > flat else { return (share / max(flat, 1e-6) * inner, 0) }
        return (inner, radius * sin((share - flat) / max(1 - flat, 1e-6) * Self.quarter))
    }

    func mesh() -> (columns: Int, points: [(world: F3, normal: F3, uv: SIMD2<Float>)]) {
        let across = Self.stops(flat.x), down = Self.stops(flat.y)
        var points: [(world: F3, normal: F3, uv: SIMD2<Float>)] = []
        points.reserveCapacity(across.count * down.count)
        for y in down {
            for x in across {
                let (runX, outX) = reach(x, flat.x, core.x), (runY, outY) = reach(y, flat.y, core.y)
                var out = SIMD2(outX, outY)
                let length = (out * out).sum().squareRoot()
                if length > radius { out *= radius / length }
                let lift = max(radius * radius - (out * out).sum(), 0).squareRoot()
                let side = SIMD2<Float>(x < 0 ? -1 : 1, y < 0 ? -1 : 1)
                let place = side * (SIMD2(runX, runY) + out)
                let bent = sides.0 * (side.x * out.x) + sides.1 * (side.y * out.y) + sides.2 * lift
                points.append((world: centre + sides.0 * place.x + sides.1 * place.y + sides.2 * (core.z + lift),
                               normal: bent / max(radius, 1e-6), uv: SIMD2(place.x / extent.x + 0.5, 0.5 - place.y / extent.y)))
            }
        }
        return (across.count, points)
    }

    @inline(__always)
    private func along(_ side: F3, _ v: RasterQuad3D) -> F4 { v.mixed(side.x, side.y, side.z) }

    @inline(__always)
    func normal(at world: RasterQuad3D, eye: F4) -> (normal: RasterQuad3D, own: SIMDMask<SIMD4<Int32>>) {
        let offset = world - RasterQuad3D(F4(centre, 0)), core = RasterQuad3D(F4(core, 0))
        let local = RasterQuad3D(along(sides.0, offset), along(sides.1, offset), along(sides.2, offset))
        let near = RasterQuad3D(local.x.atMost(core.x).atLeast(-core.x), local.y.atMost(core.y).atLeast(-core.y), local.z.atMost(core.z).atLeast(-core.z))
        let out = local - near, length = out.dot(out).squareRoot(), bends = length .> 1e-6
        let n = RasterQuad3D((out.x / length).replacing(with: 0, where: .!bends), (out.y / length).replacing(with: 0, where: .!bends),
                             (out.z / length).replacing(with: 1, where: .!bends))
        let towardsEye = RasterQuad3D(eye) - world, view = towardsEye / towardsEye.dot(towardsEye).squareRoot()
        let own = n.z + along(sides.2, view) + Self.sharedEdge, x = along(sides.0, view), y = along(sides.1, view)
        var foreign = (n.x .> Self.facing) .& (n.x + x .> own)
        foreign = foreign .| (-n.x .> Self.facing) .& (-n.x - x .> own)
        foreign = foreign .| (n.y .> Self.facing) .& (n.y + y .> own)
        foreign = foreign .| (-n.y .> Self.facing) .& (-n.y - y .> own)
        return (RasterQuad3D(n.mixed(sides.0.x, sides.1.x, sides.2.x), n.mixed(sides.0.y, sides.1.y, sides.2.y), n.mixed(sides.0.z, sides.1.z, sides.2.z)), .!foreign)
    }
}

struct PanelPaint3D {
    let picture: PanelPicture3D
    let surface: RasterSurface3D
    let tint: F4
    let shade: Float
    let bend: PanelBend3D?
}

private struct PanelFour3D<Value> {
    private var a, b, c, d: Value

    init(_ value: Value) { (a, b, c, d) = (value, value, value, value) }

    @inline(__always)
    subscript(i: Int) -> Value {
        get {
            switch i {
            case 0: a
            case 1: b
            case 2: c
            default: d
            }
        }
        set {
            switch i {
            case 0: a = newValue
            case 1: b = newValue
            case 2: c = newValue
            default: d = newValue
            }
        }
    }
}

struct PanelBrush3D {
    private struct Place {
        var world: F3
        var normal: F3
        var uv: SIMD2<Float>
    }

    private static let faintest: Float = 0.004
    private static let none = SIMDMask<SIMD4<Int32>>(repeating: false)

    let surface: Int32
    private let paint: PanelPaint3D
    private var turned = false
    private var a, b, c: Place
    private var pixels = SIMD4<Int32>(repeating: -1)
    private var waiting = 0
    private var world = RasterQuad3D(.zero)
    private var normal = RasterQuad3D(.zero)
    private var uv = RasterPoint3D(.zero, .zero)
    private var turns = PanelBrush3D.none
    private var depths = PanelFour3D(SIMD4<Float>.zero)
    private var covers = PanelFour3D(PanelBrush3D.none)

    init(_ surface: Int32, _ paint: PanelPaint3D) {
        (self.surface, self.paint) = (surface, paint)
        a = Place(world: .zero, normal: .zero, uv: .zero)
        (b, c) = (a, a)
    }

    mutating func turn(to t: RasterTriangle3D, _ frame: RasterFrame3D) {
        @inline(__always)
        func place(_ i: Int32) -> Place {
            let vertex = frame.vertices[Int(i)]
            return Place(world: vertex.world, normal: vertex.normal, uv: vertex.uv)
        }
        turned = t.turned
        (a, b, c) = (place(t.a), place(t.b), place(t.c))
    }

    @inline(__always)
    private func place(_ weight: F3) -> Place {
        let sum = weight.sum(), share = sum > 0 ? weight / sum : F3(repeating: 1 / 3)
        let normal = paint.bend == nil ? a.normal * share.x + b.normal * share.y + c.normal * share.z : .zero
        return Place(world: a.world * share.x + b.world * share.y + c.world * share.z, normal: normal, uv: a.uv * share.x + b.uv * share.y + c.uv * share.z)
    }

    @inline(__always)
    private func shaded(_ frame: RasterFrame3D, _ world: RasterQuad3D, _ flat: RasterQuad3D, _ uv: RasterPoint3D, turns: SIMDMask<SIMD4<Int32>>,
                        seen: SIMDMask<SIMD4<Int32>>) -> (color: RasterQuad3D, alpha: F4, normal: RasterQuad3D, seen: SIMDMask<SIMD4<Int32>>) {
        var normal = flat, seen = seen
        if let bend = paint.bend {
            let bent = bend.normal(at: world, eye: frame.light.eye)
            (normal, seen) = (bent.normal, seen .& bent.own)
        }
        let texel = paint.picture.sample(uv, seen: seen)
        seen = seen .& (texel.alpha .>= Self.faintest)
        guard any(seen) else { return (texel.color, texel.alpha, normal, seen) }
        let base = texel.color / texel.alpha * RasterQuad3D(paint.tint), facing = any(turns) ? normal.turned(where: turns) : normal
        let lit = frame.light.fogged(frame.light.color(paint.surface, base: base, occlusion: F4(repeating: 1), world: world, normal: facing, seen: seen), at: world)
        let mixed = (base + (lit - base) * F4(repeating: paint.shade)) * texel.alpha
        return (RasterQuad3D(RasterLight3D.share(mixed.x), RasterLight3D.share(mixed.y), RasterLight3D.share(mixed.z)), texel.alpha, normal, seen)
    }

    @inline(__always)
    func ascii(_ frame: RasterFrame3D, _ weight: RasterQuad3D, over under: SIMD4<UInt32>, seen: SIMDMask<SIMD4<Int32>>) -> (colors: SIMD4<UInt32>, infos: SIMD4<UInt32>, seen: SIMDMask<SIMD4<Int32>>) {
        let place = places(weight), made = shaded(frame, place.world, place.normal, place.uv, turns: SIMDMask(repeating: turned), seen: seen)
        guard any(made.seen) else { return (under, under, made.seen) }
        return (Self.blend(made.color, made.alpha, over: under), AsciiBuffer3D.sample(paint.surface, eye: frame.light.eye, world: place.world, normal: made.normal), made.seen)
    }

    @inline(__always)
    private static func bytes(_ source: F4, _ under: SIMD4<UInt32>, _ keep: F4) -> SIMD4<UInt32> {
        SIMD4(truncatingIfNeeded: (source * 255 + F4(small: under & 255) * keep + 0.5).atMost(255).wholeBelow.smallInteger)
    }

    @inline(__always)
    private static func blend(_ color: RasterQuad3D, _ alpha: F4, over under: SIMD4<UInt32>) -> SIMD4<UInt32> {
        let keep = 1 - alpha
        return bytes(color.x, under, keep) | bytes(color.y, under &>> 8, keep) &<< 8 | bytes(color.z, under &>> 16, keep) &<< 16 | bytes(alpha, under &>> 24, keep) &<< 24
    }

    @inline(__always)
    private static func put(_ color: F3, _ alpha: Float, _ z: SIMD4<Float>, _ covered: SIMDMask<SIMD4<Int32>>, _ depth: inout SIMD4<Float>, _ samples: inout SIMD4<UInt32>) {
        depth.replace(with: z, where: covered)
        samples.replace(with: blend(RasterQuad3D(F4(color, 0)), F4(repeating: alpha), over: samples), where: covered)
    }

    mutating func flush(_ frame: RasterFrame3D, _ depth: inout [SIMD4<Float>], _ samples: inout [SIMD4<UInt32>]) {
        guard waiting > 0 else { return }
        let made = shaded(frame, world, normal, uv, turns: turns, seen: SIMD4<Int32>(0, 1, 2, 3) .< Int32(waiting))
        for x in 0..<waiting where made.seen[x] {
            let i = Int(pixels[x])
            Self.put(made.color[x], made.alpha[x], depths[x], covers[x], &depth[i], &samples[i])
        }
        (waiting, pixels) = (0, SIMD4(repeating: -1))
    }

    @inline(__always)
    private mutating func wait(_ i: Int, _ weight: F3, _ z: SIMD4<Float>, _ covered: SIMDMask<SIMD4<Int32>>) {
        let place = place(weight), x = waiting
        (pixels[x], depths[x], covers[x], turns[x]) = (Int32(truncatingIfNeeded: i), z, covered, turned)
        (world.x[x], world.y[x], world.z[x]) = (place.world.x, place.world.y, place.world.z)
        (normal.x[x], normal.y[x], normal.z[x]) = (place.normal.x, place.normal.y, place.normal.z)
        (uv.x[x], uv.y[x]) = (place.uv.x, place.uv.y)
        waiting += 1
    }

    @inline(__always)
    private func places(_ weight: RasterQuad3D) -> (world: RasterQuad3D, normal: RasterQuad3D, uv: RasterPoint3D) {
        let sum = weight.x + weight.y + weight.z, hollow = .!(sum .> 0), third = F4(repeating: 1 / 3), part = weight / sum
        let shares = RasterQuad3D(part.x.replacing(with: third, where: hollow), part.y.replacing(with: third, where: hollow), part.z.replacing(with: third, where: hollow))
        let world = RasterQuad3D(shares.mixed(a.world.x, b.world.x, c.world.x), shares.mixed(a.world.y, b.world.y, c.world.y), shares.mixed(a.world.z, b.world.z, c.world.z))
        let normal = paint.bend == nil ? RasterQuad3D(a.normal, b.normal, c.normal, shares: shares) : world
        return (world, normal, RasterPoint3D(shares.mixed(a.uv.x, b.uv.x, c.uv.x), shares.mixed(a.uv.y, b.uv.y, c.uv.y)))
    }

    mutating func lay(_ frame: RasterFrame3D, _ t: RasterTriangle3D, top: Int, bottom: Int, _ depth: inout [SIMD4<Float>], _ samples: inout [SIMD4<UInt32>]) {
        var isTurned = false
        for y in RasterLane3D.rows(t, top: top, bottom: bottom) {
            let (from, to, base) = RasterLane3D.span(t, y), first = from.min(), last = to.max(), row = (y - top) * frame.width
            guard first <= last else { continue }
            if !isTurned { turn(to: t, frame) }
            isTurned = true
            let origin = t.weight + t.weightY * Float(y - Int(t.minY)), inner = (first: from.max(), last: to.min())
            var x = first
            while x <= last {
                let i = row + Int(x), dx = Float(x - t.minX)
                if x >= inner.first, x + 3 <= inner.last {
                    let across = dx + SIMD4<Float>(0, 1, 2, 3), slope = across * t.depth.y
                    let z = (base + slope.x, base + slope.y, base + slope.z, base + slope.w)
                    if waiting > 0, any((pixels .>= Int32(truncatingIfNeeded: i)) .& (pixels .<= Int32(truncatingIfNeeded: i + 3))) { flush(frame, &depth, &samples) }
                    let closer = (z.0 .< depth[i], z.1 .< depth[i + 1], z.2 .< depth[i + 2], z.3 .< depth[i + 3])
                    if all(closer.0 .& closer.1 .& closer.2 .& closer.3) {
                        let place = places(RasterQuad3D(F4(origin, 0)) + RasterQuad3D(F4(t.weightX, 0)) * across)
                        lay(shaded(frame, place.world, place.normal, place.uv, turns: SIMDMask(repeating: turned), seen: SIMDMask(repeating: true)), i, z, &depth, &samples)
                        x += 4
                        continue
                    }
                    guard any(closer.0 .| closer.1 .| closer.2 .| closer.3) else {
                        x += 4
                        continue
                    }
                }
                if waiting > 0, any(pixels .== Int32(truncatingIfNeeded: i)) { flush(frame, &depth, &samples) }
                let at = SIMD4(repeating: x), z = base + t.depth.y * dx, covered = (at .>= from) .& (at .<= to) .& (z .< depth[i])
                if any(covered) {
                    wait(i, origin + t.weightX * dx, z, covered)
                    if waiting == 4 { flush(frame, &depth, &samples) }
                }
                x += 1
            }
        }
    }

    @inline(__always)
    private func lay(_ made: (color: RasterQuad3D, alpha: F4, normal: RasterQuad3D, seen: SIMDMask<SIMD4<Int32>>), _ i: Int,
                     _ z: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>), _ depth: inout [SIMD4<Float>], _ samples: inout [SIMD4<UInt32>]) {
        guard any(made.seen) else { return }
        let under = (samples[i], samples[i + 1], samples[i + 2], samples[i + 3]), firsts = SIMD4(under.0.x, under.1.x, under.2.x, under.3.x)
        if all(made.seen .& (under.0 .== firsts.x) .& (under.1 .== firsts.y) .& (under.2 .== firsts.z) .& (under.3 .== firsts.w)) {
            (depth[i], depth[i + 1], depth[i + 2], depth[i + 3]) = z
            let over = Self.blend(made.color, made.alpha, over: firsts)
            samples[i] = SIMD4(repeating: over.x)
            samples[i + 1] = SIMD4(repeating: over.y)
            samples[i + 2] = SIMD4(repeating: over.z)
            samples[i + 3] = SIMD4(repeating: over.w)
        } else {
            @inline(__always)
            func put(_ x: Int, _ z: SIMD4<Float>) {
                if made.seen[x] { Self.put(made.color[x], made.alpha[x], z, SIMDMask(repeating: true), &depth[i + x], &samples[i + x]) }
            }
            put(0, z.0)
            put(1, z.1)
            put(2, z.2)
            put(3, z.3)
        }
    }
}

extension RasterFrame3D {
    @inline(__always)
    func panelBrush(_ surface: Int32) -> PanelBrush3D { PanelBrush3D(surface, panels[surfaces[Int(surface)].texture]) }

    mutating func addPanels(_ quads: [PanelQuad3D], _ view: SceneView3D) {
        firstPanel = UInt32(triangles.count)
        let white = F4(repeating: 1)
        for panel in quads {
            let node = panel.node
            var surface = RasterSurface3D(material: panel.isLit ? 1 : RasterSurface3D.unlit, roughness: 0, metalness: 0)
            (surface.culls, surface.flipsBack, surface.casts, surface.receives, surface.texture) = (false, true, false, node.receiveShadow, panels.count)
            (surface.asciiStyle, surface.asciiSet) = (node.asciiStyle & 7, asciiSets?.index(node) ?? 0)
            let c = panel.world.columns, x = F3(c.0.x, c.0.y, c.0.z) / 2, y = F3(c.1.x, c.1.y, c.1.z) / 2, middle = F3(c.3.x, c.3.y, c.3.z)
            let left: F3 = middle - x, right: F3 = middle + x
            let corners = [left - y, right - y, right + y, left + y]
            if node.castShadow, let shadow = light.shadow {
                shadow.cast(corners[0], corners[1], corners[2], culls: false)
                shadow.cast(corners[0], corners[2], corners[3], culls: false)
            }
            let base = vertices.count
            func place(_ world: F3, _ normal: F3, _ uv: SIMD2<Float>) {
                vertices.append(RasterVertex3D(clip: view.viewProj * F4(world, 1), world: world, normal: normal, color: white, uv: uv, half: half))
            }
            var indices: [UInt32] = [0, 1, 2, 0, 2, 3]
            let bend = panel.bevel > 0 ? PanelBend3D(panel.world, bevel: panel.bevel) : nil
            if let bend {
                let (columns, points) = bend.mesh()
                for point in points { place(point.world, point.normal, point.uv) }
                indices = []
                for row in 0..<points.count / columns - 1 {
                    for column in 0..<columns - 1 {
                        let i = UInt32(row * columns + column), below = i + UInt32(columns)
                        indices += [i, i + 1, below + 1, i, below + 1, below]
                    }
                }
            } else {
                let normal = simd_normalize(F3(c.2.x, c.2.y, c.2.z))
                for (corner, uv) in zip(corners, [SIMD2<Float>(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]) { place(corner, normal, uv) }
            }
            let color = F4(Float(node.color & 255), Float((node.color >> 8) & 255), Float((node.color >> 16) & 255), 0) / 255
            panels.append(PanelPaint3D(picture: panel.picture, surface: surface, tint: color, shade: min(1, max(0, node.panelShade)), bend: bend))
            add(indices[...], base: base, surface)
        }
    }
}
