import Foundation
import LoomSIMD

public final class PanelPicture3D {
    public let width: Int
    public let height: Int
    let texels: [SIMD4<UInt8>]
    private let extent: SIMD2<Float>

    public init?(width: Int, height: Int, extent: CGSize, texels: [SIMD4<UInt8>]) {
        guard width > 0, height > 0, texels.count == width * height else { return nil }
        (self.width, self.height, self.texels) = (width, height, texels)
        self.extent = SIMD2(Float(extent.width), Float(extent.height))
    }

    @inline(__always)
    private func texel(_ x: Int, _ y: Int) -> F4 { F4(texels[y * width + x]) }

    func sample(_ uv: SIMD2<Float>) -> F4 {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        let x = min(max(uv.x * extent.x - 0.5, 0), Float(width - 1)), y = min(max(uv.y * extent.y - 0.5, 0), Float(height - 1))
        let x0 = Int(x), y0 = Int(y), x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let across = x - Float(x0), down = y - Float(y0)
        let upper = texel(x0, y0) * (1 - across) + texel(x1, y0) * across
        let lower = texel(x0, y1) * (1 - across) + texel(x1, y1) * across
        return (upper * (1 - down) + lower * down) / 255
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

    func normal(at world: F3, eye: F3) -> F3? {
        let offset = world - centre
        let local = F3((offset * sides.0).sum(), (offset * sides.1).sum(), (offset * sides.2).sum())
        let out = local - pointwiseMax(-core, pointwiseMin(core, local)), length = simd_length(out)
        let n = length > 1e-6 ? out / length : F3(0, 0, 1)
        let view = simd_normalize(eye - world)
        let own = n.z + (sides.2 * view).sum() + Self.sharedEdge
        for (reach, side) in [(n.x, sides.0), (-n.x, -sides.0), (n.y, sides.1), (-n.y, -sides.1)] where reach > Self.facing && reach + (side * view).sum() > own { return nil }
        return sides.0 * n.x + sides.1 * n.y + sides.2 * n.z
    }
}

struct PanelPaint3D {
    let picture: PanelPicture3D
    let surface: RasterSurface3D
    let tint: F4
    let shade: Float
    let bend: PanelBend3D?
}

struct PanelBrush3D: RasterOverlay3D {
    static let writesDepth = true

    private let paint: PanelPaint3D
    private let light: RasterLight3D
    private let turned: Bool
    private let a, b, c: RasterVertex3D

    init(_ frame: RasterFrame3D, _ t: RasterTriangle3D) {
        paint = frame.panels[frame.surfaces[Int(t.surface)].texture]
        light = frame.light
        turned = t.turned
        (a, b, c) = (frame.vertices[Int(t.a)], frame.vertices[Int(t.b)], frame.vertices[Int(t.c)])
    }

    private func place(_ weight: F3) -> (world: F4, normal: F4, uv: SIMD2<Float>)? {
        let sum = weight.sum(), share = sum > 0 ? weight / sum : F3(repeating: 1 / 3)
        let world = a.world * share.x + b.world * share.y + c.world * share.z
        var normal = a.normal * share.x + b.normal * share.y + c.normal * share.z
        if let bend = paint.bend {
            guard let bent = bend.normal(at: world, eye: F3(light.eye.x, light.eye.y, light.eye.z)) else { return nil }
            normal = bent
        }
        return (F4(world, 0), F4(normal, 0), a.uv * share.x + b.uv * share.y + c.uv * share.z)
    }

    private func color(_ world: F4, _ normal: F4, _ uv: SIMD2<Float>) -> F4 {
        let texel = paint.picture.sample(uv)
        guard texel.w >= 0.004 else { return .zero }
        let base = texel / texel.w * paint.tint
        let lit = light.fogged(light.color(paint.surface, base: base, occlusion: 1, world: world, normal: turned ? -normal : normal), at: world)
        let mixed = (base + (lit - base) * paint.shade) * texel.w
        var color = pointwiseMin(mixed.replacing(with: 0, where: .!(mixed .> 0)), F4(repeating: 1))
        color.w = texel.w
        return color
    }

    func color(_ weight: F3) -> F4 {
        guard let (world, normal, uv) = place(weight) else { return .zero }
        return color(world, normal, uv)
    }

    func ascii(_ weight: F3) -> (color: F4, info: SIMD4<UInt8>) {
        guard let (world, normal, uv) = place(weight) else { return (.zero, AsciiBuffer3D.clear) }
        return (color(world, normal, uv), AsciiBuffer3D.sample(paint.surface, eye: light.eye, world: world, normal: normal))
    }

    func blend(_ source: F4, over target: SIMD4<UInt8>) -> SIMD4<UInt8> { mix(source, target, keeping: 1 - source.w) }
}

extension RasterFrame3D {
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
