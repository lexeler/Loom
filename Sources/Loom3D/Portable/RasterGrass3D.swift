import Foundation
import LoomSIMD

struct GrassSpans3D {
    static let rows = 32
    private var starts = [Int32](repeating: -1, count: RasterGrass3D.letters * 8)
    private var spans: [SIMD2<Float>] = []
    private var shares: [Float] = []

    var bytes: Int {
        spans.capacity * MemoryLayout<SIMD2<Float>>.stride + shares.capacity * MemoryLayout<Float>.stride + starts.capacity * MemoryLayout<Int32>.stride
    }

    func share(_ start: Int) -> Float { shares[start / Self.rows] }

    mutating func start(_ key: Int, _ glyph: RasterGlyph3D, level: Int) -> Int {
        let known = starts[key * 8 + level]
        guard known < 0 else { return Int(known) }
        let start = spans.count
        starts[key * 8 + level] = Int32(start)
        spans.append(contentsOf: repeatElement(SIMD2(.infinity, -.infinity), count: Self.rows))
        for level in level...min(level + 1, 6) {
            let width = max(1, RasterGlyph3D.width >> level), height = max(1, RasterGlyph3D.height >> level)
            let size = SIMD2(Float(width), Float(height)), step = Float(1 << level) / SIMD2(Float(RasterGlyph3D.width), Float(RasterGlyph3D.height))
            for y in 0..<height {
                func isInk(_ x: Int) -> Bool { glyph.ink((SIMD2(Float(x), Float(y)) + 0.5) / size, SIMD2(step.x, 0), SIMD2(0, step.y)) > 0.25 }
                guard let first = (0..<width).first(where: isInk), let last = (first..<width).last(where: isInk) else { continue }
                let from = first == 0 ? -.infinity : (Float(first) - 0.51) / size.x, to = last == width - 1 ? .infinity : (Float(last) + 1.51) / size.x
                let bottom = y == height - 1 ? Self.rows - 1 : Self.row((Float(y) + 1.51) / size.y)
                for row in start + Self.row((Float(y) - 0.51) / size.y)...start + bottom {
                    spans[row] = SIMD2(min(spans[row].x, from), max(spans[row].y, to))
                }
            }
        }
        shares.append(spans[start...].reduce(0) { $0 + max(0, min($1.y, 1) - max($1.x, 0)) } / Float(Self.rows))
        return start
    }

    @inline(__always)
    private static func row(_ v: Float) -> Int { Int((v * Float(rows)).clamped(0...Float(rows - 1))) }

    @inline(__always)
    func span(_ start: Int, _ from: Float, _ to: Float) -> SIMD2<Float> {
        var row = start + Self.row(min(from, to)), span = spans[row]
        let last = start + Self.row(max(from, to))
        while row < last {
            row += 1
            span = SIMD2(min(span.x, spans[row].x), max(span.y, spans[row].y))
        }
        return span
    }
}

struct GrassRows3D {
    private let all: SIMD2<Float>
    private let spans: Int
    private let slack: Float
    private let base, dx, dy, slope, reach: F4

    @inline(never)
    init(_ box: Range<Int>, base: F4, dx: F4, dy: F4, spans: Int, _ size: SIMD2<Float>) {
        func magnitude(_ v: F4) -> F4 { pointwiseMax(v, -v) }
        (all, self.spans) = (SIMD2(Float(box.lowerBound), Float(box.upperBound)), spans)
        (self.base, self.dx, self.dy) = (base, dx, dy)
        let largest: F4 = magnitude(base) + magnitude(dx) * size.x + magnitude(dy) * size.y
        slack = max(largest.x, largest.y, largest.z) * 4e-6
        slope = Self.edges(dx)
        let down = Self.edges(dy)
        var farthest = F4(repeating: -.infinity)
        for i in 0..<4 { farthest = pointwiseMax(farthest, slope * RasterLane3D.samplesX[i] + down * RasterLane3D.samplesY[i]) }
        reach = farthest + slack
    }

    @inline(__always)
    private static func edges(_ v: F4) -> F4 { F4(v.x, v.z - v.x, v.y, v.z - v.y) }

    @inline(__always)
    private static func cut(_ range: SIMD2<Float>, _ start: F4, _ slope: F4) -> SIMD2<Float> {
        let edges = -start / slope
        let first = F4(repeating: range.x).replacing(with: edges - 1, where: (slope .> 0) .& (edges - 1 .> range.x))
        let last = F4(repeating: range.y).replacing(with: edges + 2, where: (slope .< 0) .& (edges + 2 .< range.y))
        return SIMD2(max(max(first.x, first.y), max(first.z, first.w)), min(min(last.x, last.y), min(last.z, last.w)))
    }

    @inline(never)
    func columns(_ y: Int, _ table: GrassSpans3D) -> Range<Int> {
        let row = base + dy * Float(y)
        var range = Self.cut(all, Self.edges(row) + reach, slope)
        guard range.x < range.y else { return 0..<0 }
        let at = row + (dx + dy) * 0.5, a = at + dx * range.x, b = at + dx * range.y, nearest = min(a.z, b.z)
        if nearest > slack, max(a.z, b.z) < .infinity {
            let v = a.y / a.z, w = b.y / b.z, error = slack / nearest
            let span = table.span(spans, min(v, w) - error, max(v, w) + error)
            guard span.x < span.y else { return 0..<0 }
            var start = F4(repeating: 1), slope = F4.zero
            if span.x > -.infinity { (start.x, slope.x) = (at.x - span.x * at.z + slack, dx.x - span.x * dx.z) }
            if span.y < .infinity { (start.y, slope.y) = (span.y * at.z - at.x + slack, span.y * dx.z - dx.x) }
            range = Self.cut(range, start, slope)
            guard range.x < range.y else { return 0..<0 }
        }
        return Int(range.x)..<Int(range.y)
    }
}

struct GrassBlade3D {
    let origin, across, down: F3
    let tint: F4
    let receives: Bool
    let asciiStyle, asciiSet: UInt8
    let glyph: RasterGlyph3D
    let filter: RasterGlyph3D.Filter
    let filled: Float
    let left, right, top, bottom: Int
    var rows = -1
    let base, dx, dy: F4

    init?(origin: F3, across: F3, down: F3, tint: F4, node: Node3D, asciiSet: UInt8, glyph: RasterGlyph3D, projection: M4, half: SIMD2<Float>) {
        let a = projection * F4(origin, 1), u = projection * F4(across, 0), v = projection * F4(down, 0)
        let b = a + u, c = a + v, d = b + v
        guard max(a.z, b.z, c.z, d.z) >= 0 else { return nil }
        let size = half * 2
        var low = SIMD2<Float>.zero, high = size, filled: Float = 0
        if min(a.w, b.w, c.w, d.w) > 0 {
            func pixel(_ p: F4) -> SIMD2<Float> { half + SIMD2(p.x, -p.y) / p.w * half }
            let p = pixel(a), q = pixel(b), r = pixel(c), s = pixel(d)
            let least = pointwiseMin(pointwiseMin(p, q), pointwiseMin(r, s)), most = pointwiseMax(pointwiseMax(p, q), pointwiseMax(r, s))
            let box = most - least, along = q - p, up = r - p
            filled = abs(along.x * up.y - along.y * up.x) / (box.x * box.y)
            low = pointwiseMax(low, least)
            high = pointwiseMin(high, most)
        }
        self.filled = filled
        guard low.x < high.x, low.y < high.y else { return nil }
        left = Int(low.x)
        right = Int(high.x.rounded(.up))
        top = Int(low.y)
        bottom = Int(high.y.rounded(.up))
        func screen(_ p: F4) -> F3 { F3((p.x + p.w) * half.x, (p.w - p.y) * half.y, p.w) }
        let (x, y, start) = RasterMaterials3D.inverse((screen(u), screen(v), screen(a)))
        let z = F3(u.z, v.z, a.z)
        base = F4(start, simd_dot(z, start))
        dx = F4(x, simd_dot(z, x))
        dy = F4(y, simd_dot(z, y))
        guard x != .zero, y != .zero, (base * 0).sum() == 0, (dx * 0).sum() == 0, (dy * 0).sum() == 0 else { return nil }
        let w = (a.w + d.w) * 0.5
        func slope(_ delta: F3) -> SIMD2<Float> { (SIMD2(delta.x, delta.y) - delta.z * 0.5) * w }
        filter = RasterGlyph3D.Filter(dx: slope(x), dy: slope(y))
        self.origin = origin
        self.across = across
        self.down = down
        self.tint = tint
        receives = node.receiveShadow
        asciiStyle = node.asciiStyle & 7
        self.asciiSet = asciiSet
        self.glyph = glyph
    }

    @inline(__always)
    func ink(_ center: F4, _ surface: RasterSurface3D, _ light: RasterLight3D) -> (pixel: SIMD4<UInt8>, world: F4)? {
        let uv = SIMD2(center.x, center.y) / center.z
        guard glyph.covers(uv, filter: filter) else { return nil }
        let world = F4(origin + across * uv.x + down * uv.y, 0)
        let base = tint * (0.7 + (1 - uv.y) * 0.4)
        let lit = light.color(surface, base: base, occlusion: 1, world: world, normal: F4(0, 1, 0, 0))
        return (RasterLane3D.bytes(light.fogged(lit, at: world)), world)
    }
}

final class RasterGrass3D {
    private static let leastSaving: Float = 6
    var narrow = 6
    static let letters = 3 * 256
    private var glyphs = [RasterGlyph3D??](repeating: nil, count: letters)
    private var spans = GrassSpans3D()
    private var rows: [GrassRows3D] = []
    private var blades: [GrassBlade3D] = []
    private var bands: [[UInt32]] = []
    private var pushers: [F3] = []
    private(set) var animating = false
    var hasBlades: Bool { !blades.isEmpty }
    var cutBlades: Int { rows.count }

    var bytes: Int {
        blades.capacity * MemoryLayout<GrassBlade3D>.stride + bands.reduce(0) { $0 + $1.capacity * 4 }
            + glyphs.reduce(0) { $0 + (($1 ?? nil)?.bytes ?? 0) } + spans.bytes
            + rows.capacity * MemoryLayout<GrassRows3D>.stride
    }

    func prepare(_ fields: [(Node3D, GlyphGrass3D)], _ scene: Scene3DModel, _ view: SceneView3D, _ frame: inout RasterFrame3D, mask: SceneGlyph3D) {
        let count = frame.bands.count
        animating = false
        blades.removeAll(keepingCapacity: true)
        rows.removeAll(keepingCapacity: true)
        if bands.count != count { bands = Array(repeating: [], count: count) }
        for band in bands.indices {
            let keep = bands[band].capacity <= max(4096, bands[band].count * 4)
            bands[band].removeAll(keepingCapacity: keep)
        }
        pushers.removeAll(keepingCapacity: true)
        for p in scene.grassPushers {
            guard let node = scene.node(p.id), node.shown else { continue }
            let at = node.worldPosition
            pushers.append(F3(at.x, at.z, p.radius))
        }
        var available = max(65_536, frame.width * frame.height * 16)
        for (i, field) in fields.enumerated() {
            let share = available / (fields.count - i)
            let set = frame.asciiSets?.index(field.0) ?? 0
            available -= add(field.0, field.1, scene, view, half: frame.half, mask: mask, budget: share, asciiSet: set)
        }
    }

    private static func coprimeStep(_ count: Int) -> Int {
        var step = max(1, Int(Double(count) * ((5.0.squareRoot() - 1) / 2)))
        while step > 1 {
            var a = count, b = step
            while b != 0 { (a, b) = (b, a % b) }
            if a == 1 { break }
            step -= 1
        }
        return step
    }

    private func bend(at root: F3) -> F3 {
        var bend = F3.zero
        for p in pushers {
            let d = SIMD2(root.x - p.x, root.z - p.y), distance = simd_length(d)
            guard distance < p.z, distance >= 1e-3 else { continue }
            let f = 1 - distance / p.z
            bend += F3(d.x / distance, 1, d.y / distance) * (f * f)
        }
        return bend
    }

    private func add(_ node: Node3D, _ grass: GlyphGrass3D, _ scene: Scene3DModel, _ view: SceneView3D, half: SIMD2<Float>, mask: SceneGlyph3D, budget: Int, asciiSet: UInt8) -> Int {
        let step = Self.coprimeStep(grass.cards.count)
        var area = budget, index = 0
        let matrix = node.instance, axis = matrix.columns.1
        let scale = simd_length(F3(axis.x, axis.y, axis.z)), color = Scene3DModel.rgb(node.color)
        let live = grass.live, start = blades.count, phases = view.phases
        let time = Float(scene.time.truncatingRemainder(dividingBy: ScenePhases3D.clockWrap))
        let clock = scene.time * Double(live.rate) * 2 * .pi + phases.gustTurns * Double(live.wind) * 1.5
        let cycle = Float(clock.truncatingRemainder(dividingBy: 2 * .pi))
        for _ in grass.cards.indices {
            let card = grass.cards[index]
            index += step
            if index >= grass.cards.count { index -= grass.cards.count }
            let code = Int(card.glyph & 255), key = code + grass.weight * 256
            let known = glyphs[key], made = known ?? RasterGlyph3D(code, weight: grass.weight, codes: scene.glyphCodes, mask: mask)
            if known == nil { glyphs[key] = .some(made) }
            guard let glyph = made else { continue }
            let at = matrix * F4(card.x, card.y, card.z, 1), root = F3(at.x, at.y, at.z)
            let toEye = view.eye - root, h = card.height * scale
            let facing = simd_length(toEye) > 1e-4 ? simd_normalize(toEye) : F3(0, 0, 1)
            let side = simd_cross(F3(0, 1, 0), facing)
            let right = simd_length(side) > 1e-3 ? simd_normalize(side) : F3(1, 0, 0)
            let up = simd_normalize(simd_cross(facing, right))
            let phase = Float(card.glyph >> 24) / 255 * 6.2831
            let sway = sin(Float(phases.sway) + root.x * 0.7 + root.z * 0.4 + phase) * 0.12 * grass.sway * Float(phases.gust)
            let push = bend(at: root)
            var wave: Float = 0
            if live.enabled {
                let motion = simd_length(SIMD2(push.x, push.z)) + push.y
                wave = sin(cycle + live.wind * 1.5 * phases.gustWave(root, time) + live.motion * motion * 3 + phase)
            }
            let bent = F3(push.x, -min(push.y, 1) * 0.45, push.z)
            let rise = (up * (1 + 0.08 * wave) + right * sway + bent) * h
            let across = right * (0.625 * h), tint = color * Scene3DModel.rgb(card.color) * (1 + 0.12 * wave)
            guard var blade = GrassBlade3D(origin: root + rise - across * 0.5, across: across, down: -rise, tint: F4(tint, 1),
                                           node: node, asciiSet: asciiSet, glyph: glyph, projection: view.viewProj, half: half) else { continue }
            let cost = (blade.right - blade.left) * (blade.bottom - blade.top)
            guard cost <= area else { continue }
            area -= cost
            let width = blade.right - blade.left
            if width > narrow {
                let start = spans.start(key, glyph, level: blade.filter.level)
                if Float(width) * (1 - blade.filled * spans.share(start)) > Self.leastSaving {
                    blade.rows = rows.count
                    rows.append(GrassRows3D(blade.left..<blade.right, base: blade.base, dx: blade.dx, dy: blade.dy, spans: start, half * 2))
                }
            }
            let id = UInt32(blades.count)
            blades.append(blade)
            for band in (blade.top / RasterLane3D.bandHeight)...((blade.bottom - 1) / RasterLane3D.bandHeight) { bands[band].append(id) }
            if area == 0 { break }
        }
        if blades.count > start, grass.sway > 0 || live.rate > 0 { animating = true }
        return budget - area
    }

    func draws(_ band: Int) -> Bool { !bands[band].isEmpty }

    func drawAscii(_ frame: RasterFrame3D, top: Int, bottom: Int, start: Int, buffer: inout AsciiBuffer3D, pixels: inout [UInt8]) {
        let spans = spans, rows = rows
        var surface = RasterSurface3D(material: 1, roughness: 0, metalness: 0)
        for id in bands[top / RasterLane3D.bandHeight] {
            let blade = blades[Int(id)]
            surface.receives = blade.receives
            surface.asciiStyle = blade.asciiStyle
            surface.asciiSet = blade.asciiSet
            let offset = (blade.dx + blade.dy) * 0.5, all = blade.left..<blade.right, isCut = blade.rows >= 0
            for y in max(top, blade.top)..<min(bottom, blade.bottom) {
                let row = start + (y - top) * frame.width, origin = blade.base + blade.dy * Float(y)
                for x in isCut ? rows[blade.rows].columns(y, spans) : all {
                    let i = row + x, center = origin + blade.dx * Float(x) + offset
                    guard center.w >= 0, center.w < buffer.depth[i],
                          center.x >= 0, center.x < center.z, center.y >= 0, center.y < center.z,
                          let ink = blade.ink(center, surface, frame.light) else { continue }
                    buffer.depth[i] = center.w
                    buffer.info[i] = AsciiBuffer3D.sample(surface, eye: frame.light.eye, world: ink.world, normal: F4(0, 1, 0, 0))
                    RasterLane3D.put(ink.pixel, &pixels, i * 4)
                }
            }
        }
    }

    func draw(_ frame: RasterFrame3D, top: Int, bottom: Int, depth: inout [SIMD4<Float>], samples: inout [SIMD4<UInt32>]) {
        let spans = spans, rows = rows
        var surface = RasterSurface3D(material: 1, roughness: 0, metalness: 0)
        let sx = RasterLane3D.samplesX, sy = RasterLane3D.samplesY
        for id in bands[top / RasterLane3D.bandHeight] {
            let blade = blades[Int(id)]
            let dx = blade.dx, dy = blade.dy, all = blade.left..<blade.right, isCut = blade.rows >= 0
            let du = sx * dx.x + sy * dy.x, dv = sx * dx.y + sy * dy.y
            let dq = sx * dx.z + sy * dy.z, dz = sx * dx.w + sy * dy.w
            surface.receives = blade.receives
            for y in max(top, blade.top)..<min(bottom, blade.bottom) {
                let row = (y - top) * frame.width, origin = blade.base + dy * Float(y)
                for x in isCut ? rows[blade.rows].columns(y, spans) : all {
                    let i = row + x, at = origin + dx * Float(x)
                    let z = dz + at.w
                    var covered = (z .< depth[i]) .& (z .>= 0)
                    guard any(covered) else { continue }
                    let u = du + at.x, v = dv + at.y, q = dq + at.z
                    covered = covered .& (u .>= 0) .& (u .< q) .& (v .>= 0) .& (v .< q)
                    guard any(covered) else { continue }
                    let center = at + (dx + dy) * 0.5
                    guard let pixel = blade.ink(center, surface, frame.light)?.pixel else { continue }
                    depth[i] = depth[i].replacing(with: z, where: covered)
                    samples[i].replace(with: RasterLane3D.packed(pixel), where: covered)
                }
            }
        }
    }
}
