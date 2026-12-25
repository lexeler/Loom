import Foundation
import LoomSIMD

public enum ParticleKind: String {
    case soft, rope, chain, cloth, fluid, particles
}

public struct ParticleEdge {
    public let a: Int
    public let b: Int
    public let length: Float
    public private(set) var intact = true

    mutating func tear() { intact = false }
}

public struct ParticleBody {
    public static let interval: Float = SoftStep.interval
    public static let maxParticles = 96
    public static let maxEdges = 512

    public let kind: ParticleKind
    public let radius: Float
    public let triangles: [SIMD3<Int>]
    public let restMeasure: Float
    public let is3D: Bool
    public private(set) var positions: [SIMD3<Float>]
    public private(set) var previous: [SIMD3<Float>]
    public private(set) var edges: [ParticleEdge]
    public private(set) var sleeping = false
    public private(set) var torn = 0
    public var gravityScale: Float = 1
    public var category: UInt32 = 1
    public var mask: UInt32 = .max

    private let rest: [SIMD3<Float>]
    private let restNorm: Float
    private let weights: [Float]
    private let hasPins: Bool
    private let invRestMeasure: Float
    private let pressure: Float
    private let compressibility: Float
    private let minimumMeasure: Float
    private let stiffness: Float
    private let tearRatio: Float
    private let damping: Float
    private var velocities: [SIMD3<Float>]
    private var gradients: [SIMD3<Float>]
    private var density: [Float] = []
    private var neighbors: [SIMD2<Int>] = []
    private var laneX: [SIMD4<Float>] = []
    private var laneY: [SIMD4<Float>] = []
    private var laneZ: [SIMD4<Float>] = []
    private var quietSteps = 0
    private var grab: (index: Int, target: SIMD3<Float>)?

    public init(kind: ParticleKind, center: SIMD3<Float>, size: SIMD3<Float>, count: Int, is3D: Bool = false,
                pressure: Float = 1, compressibility: Float = 0.001, minimumMeasure: Float = 0.55,
                stiffness: Float = 0.6, tearRatio: Float = 0, damping: Float = 3,
                pinned: Bool = false, velocity: SIMD3<Float> = .zero, seed: UInt64 = 1) {
        self.kind = kind
        self.is3D = is3D
        self.pressure = pressure
        self.compressibility = compressibility
        self.minimumMeasure = minimumMeasure
        self.stiffness = stiffness
        self.tearRatio = tearRatio
        self.damping = damping
        let count = min(max(count, 4), Self.maxParticles)
        let half = simd_max(size * 0.5, SIMD3<Float>(repeating: 0.001))
        var vertices: [SIMD3<Float>] = []
        var faces: [SIMD3<Int>] = []
        var pins: Set<Int> = []
        var pairs: [SIMD2<Int>] = []
        var uniquePairs: Set<SIMD2<Int>> = []
        func connect(_ first: Int, _ second: Int) {
            let pair = SIMD2(min(first, second), max(first, second))
            if uniquePairs.insert(pair).inserted { pairs.append(pair) }
        }
        switch kind {
        case .soft where is3D:
            vertices = [SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0), SIMD3(0, -1, 0)]
            for i in 0..<4 {
                faces.append(SIMD3(i, (i + 1) % 4, 4))
                faces.append(SIMD3((i + 1) % 4, i, 5))
            }
            while vertices.count + faces.count * 3 / 2 <= count {
                var midpoints: [SIMD2<Int>: Int] = [:]
                func midpoint(_ a: Int, _ b: Int) -> Int {
                    let key = SIMD2(min(a, b), max(a, b))
                    if let index = midpoints[key] { return index }
                    let index = vertices.count
                    vertices.append(simd_normalize(vertices[a] + vertices[b]))
                    midpoints[key] = index
                    return index
                }
                var refined: [SIMD3<Int>] = []
                for f in faces {
                    let a = midpoint(f.x, f.y), b = midpoint(f.y, f.z), c = midpoint(f.z, f.x)
                    refined.append(contentsOf: [SIMD3(f.x, a, c), SIMD3(a, f.y, b), SIMD3(c, b, f.z), SIMD3(a, b, c)])
                }
                faces = refined
            }
            vertices = vertices.map { $0 * half }
            for f in faces { connect(f.x, f.y); connect(f.y, f.z); connect(f.z, f.x) }
            radius = min(half.x, half.y, half.z) * 0.07
        case .soft:
            for i in 0..<max(8, count) {
                let angle = 2 * Float.pi * Float(i) / Float(max(8, count))
                vertices.append(SIMD3(cos(angle) * half.x, sin(angle) * half.y, 0))
                connect(i, (i + 1) % max(8, count))
            }
            radius = min(half.x, half.y) * 0.04
        case .rope, .chain:
            for i in 0..<count {
                vertices.append(SIMD3((2 * Float(i) / Float(count - 1) - 1) * half.x, 0, 0))
                if i > 0 { connect(i - 1, i) }
                if kind == .chain && i > 1 { connect(i - 2, i) }
            }
            if pinned { pins.insert(0) }
            radius = min(half.y, half.x / Float(count))
        case .cloth:
            let columns = Int(Float(count).squareRoot())
            let rows = count / columns
            for row in 0..<rows {
                for col in 0..<columns {
                    let i = row * columns + col
                    let x = (2 * Float(col) / Float(columns - 1) - 1) * half.x
                    let y = (2 * Float(row) / Float(rows - 1) - 1) * half.y
                    vertices.append(SIMD3(x, is3D ? -y : y, 0))
                    if col > 0 { connect(i - 1, i) }
                    if row > 0 { connect(i - columns, i) }
                    if row > 0 && col > 0 {
                        connect(i - columns - 1, i)
                        connect(i - 1, i - columns)
                        faces.append(SIMD3(i - columns - 1, i - columns, i))
                        faces.append(SIMD3(i - columns - 1, i, i - 1))
                    }
                }
            }
            if pinned { pins = [0, columns - 1] }
            radius = min(half.x, half.y) / Float(max(columns, rows)) * 0.25
        case .fluid, .particles:
            let columns = Int(Float(count).squareRoot())
            let rows = (count + columns - 1) / columns
            let spacing = min(2 * half.x / Float(columns), 2 * half.y / Float(rows))
            var random = seed
            for i in 0..<count {
                random = random &* 6364136223846793005 &+ 1442695040888963407
                let jitter = Float(random >> 48) / 65535 - 0.5
                let x = Float(i % columns) - Float(columns - 1) * 0.5
                let y = Float(i / columns) - Float(rows - 1) * 0.5
                vertices.append(SIMD3(x + jitter * 0.18, y - jitter * 0.18, 0) * spacing)
            }
            radius = spacing * 0.36
        }
        triangles = faces
        rest = vertices
        var normSum: Float = 0
        for p in vertices { normSum += simd_length_squared(p) }
        restNorm = normSum
        positions = vertices.map { $0 + center }
        previous = positions
        weights = vertices.indices.map { pins.contains($0) ? 0 : 1 }
        hasPins = !pins.isEmpty
        velocities = weights.map { velocity * $0 }
        gradients = Array(repeating: .zero, count: vertices.count)
        edges = pairs.map { ParticleEdge(a: $0.x, b: $0.y, length: simd_distance(vertices[$0.x], vertices[$0.y])) }
        let m = Self.measure(vertices, triangles: faces, is3D: is3D)
        restMeasure = m
        invRestMeasure = m > 0 ? 1 / m : 0
        if kind == .fluid || kind == .particles {
            let blocks = (vertices.count + 3) >> 2
            let nan4 = SIMD4<Float>(repeating: .nan)
            laneX = Array(repeating: nan4, count: blocks)
            laneY = Array(repeating: nan4, count: blocks)
            laneZ = Array(repeating: nan4, count: blocks)
            if kind == .fluid {
                density = Array(repeating: 1, count: vertices.count)
                neighbors.reserveCapacity(Self.maxEdges)
            }
        }
    }

    public var center: SIMD3<Float> {
        var sum = SIMD3<Float>.zero
        for p in positions { sum += p }
        return sum / Float(positions.count)
    }

    public var bounds: (lower: SIMD3<Float>, upper: SIMD3<Float>) {
        var lower = positions[0], upper = lower
        for i in 1..<positions.count {
            let p = positions[i]
            lower = simd_min(lower, p)
            upper = simd_max(upper, p)
        }
        return (lower, upper)
    }

    public var measure: Float { Self.measure(positions, triangles: triangles, is3D: is3D) }

    static func measure(_ points: [SIMD3<Float>], triangles: [SIMD3<Int>], is3D: Bool) -> Float {
        let origin = points[0]
        if is3D {
            var sum: Float = 0
            for face in triangles {
                sum += simd_dot(points[face.x] - origin, simd_cross(points[face.y] - origin, points[face.z] - origin)) / 6
            }
            return sum
        }
        let n = points.count
        var sum: Float = 0
        var prev = points[0] - origin
        for i in 1..<n {
            let cur = points[i] - origin
            sum += prev.x * cur.y - prev.y * cur.x
            prev = cur
        }
        return sum * 0.5
    }

    public func sample(_ index: Int, alpha: Float) -> SIMD3<Float> {
        previous[index] + (positions[index] - previous[index]) * alpha
    }

    public mutating func wake() {
        sleeping = false
        quietSteps = 0
    }

    public mutating func move(by delta: SIMD3<Float>) {
        for i in positions.indices {
            positions[i] += delta
            previous[i] += delta
        }
        wake()
    }

    public mutating func kick(_ velocity: SIMD3<Float>, replacing: Bool = false) {
        for i in velocities.indices where weights[i] > 0 {
            velocities[i] = (replacing ? .zero : velocities[i]) + velocity
        }
        wake()
    }

    public mutating func beginGrab(at point: SIMD3<Float>, reach: Float = .greatestFiniteMagnitude) -> SIMD3<Float>? {
        var distance = reach * reach
        var nearest: Int?
        for i in positions.indices where weights[i] > 0 {
            let d = simd_distance_squared(point, positions[i])
            if d < distance { (nearest, distance) = (i, d) }
        }
        guard let nearest else { return nil }
        grab = (nearest, positions[nearest])
        wake()
        return positions[nearest] - point
    }

    public mutating func updateGrab(_ point: SIMD3<Float>?) {
        if let point { grab?.target = point } else { grab = nil }
        wake()
    }

    public mutating func step(gravity: SIMD3<Float>, acceleration: (SIMD3<Float>, SIMD3<Float>) -> SIMD3<Float> = { _, _ in .zero },
                              project: (SIMD3<Float>, SIMD3<Float>, Float) -> SIMD3<Float> = { point, _, _ in point }) {
        guard !sleeping else { return }
        let h = Self.interval
        torn = 0
        let attenuation = 1 / (1 + damping * h)
        let scaledGravity = gravity * gravityScale
        let n = positions.count
        if !hasPins {
            for i in 0..<n {
                let p = positions[i]
                previous[i] = p
                let total = scaledGravity + acceleration(p, velocities[i])
                let v = velocities[i] * attenuation + total * h
                velocities[i] = v
                positions[i] = p + v * h
            }
        } else {
            for i in 0..<n {
                let p = positions[i]
                previous[i] = p
                if weights[i] > 0 {
                    let total = scaledGravity + acceleration(p, velocities[i])
                    let v = velocities[i] * attenuation + total * h
                    velocities[i] = v
                    positions[i] = p + v * h
                }
            }
        }
        var pressureLambda: Float = 0
        for iteration in 0..<3 {
            if let grab { positions[grab.index] += (grab.target - positions[grab.index]) * 0.22 }
            if kind == .fluid || kind == .particles {
                if iteration == 0 { solveParticles() }
            } else {
                solveEdges()
            }
            if kind == .soft {
                if !is3D { matchRing() }
                solvePressure(&pressureLambda)
            }
            if !hasPins {
                for i in 0..<n {
                    positions[i] = project(positions[i], previous[i], radius)
                }
            } else {
                for i in 0..<n where weights[i] > 0 {
                    positions[i] = project(positions[i], previous[i], radius)
                }
            }
        }
        if kind == .soft && collapsedOrTangled() {
            for i in 0..<n { positions[i] = previous[i] }
        }
        var speedSquared: Float = 0
        if !hasPins {
            for i in 0..<n {
                let delta = positions[i] - previous[i]
                velocities[i] = delta / h
                speedSquared = max(speedSquared, simd_length_squared(delta))
            }
        } else {
            for i in 0..<n where weights[i] > 0 {
                let delta = positions[i] - previous[i]
                velocities[i] = delta / h
                speedSquared = max(speedSquared, simd_length_squared(delta))
            }
        }
        let tolerance = max(radius * 0.0005, 0.000015)
        quietSteps = speedSquared < tolerance * tolerance && grab == nil ? quietSteps + 1 : 0
        if quietSteps >= 96 {
            sleeping = true
            for i in 0..<n { previous[i] = positions[i] }
        }
    }

    private func collapsedOrTangled() -> Bool {
        let center = self.center
        let minMeasure = restMeasure * 0.08
        if is3D {
            var vol: Float = 0
            for face in triangles {
                let u = positions[face.x] - center, v = positions[face.y] - center, w = positions[face.z] - center
                let d = simd_dot(u, simd_cross(v, w))
                if d < 0 { return true }
                vol += d
            }
            return vol / 6 < minMeasure
        } else {
            let n = positions.count
            var area: Float = 0
            let first = positions[0] - center
            var u = first
            for i in 1..<n {
                let v = positions[i] - center
                let c = u.x * v.y - u.y * v.x
                if c < 0 { return true }
                area += c
                u = v
            }
            let last = u.x * first.y - u.y * first.x
            if last < 0 { return true }
            return (area + last) * 0.5 < minMeasure
        }
    }

    private mutating func solveEdges() {
        let canTear = kind != .soft && tearRatio > 1
        if !canTear {
            if !hasPins {
                let halfStiff = stiffness * 0.5
                for i in edges.indices {
                    let edge = edges[i]
                    guard edge.intact else { continue }
                    let ia = edge.a, ib = edge.b
                    let a = positions[ia], b = positions[ib]
                    let delta = b - a
                    let distSq = simd_length_squared(delta)
                    let distance = distSq.squareRoot()
                    guard distance > 0.000001 else { continue }
                    let correction = delta * ((distance - edge.length) * halfStiff / distance)
                    positions[ia] = a + correction
                    positions[ib] = b - correction
                }
            } else {
                for i in edges.indices {
                    let edge = edges[i]
                    guard edge.intact else { continue }
                    let ia = edge.a, ib = edge.b
                    let weightA = weights[ia], weightB = weights[ib]
                    let weight = weightA + weightB
                    guard weight > 0 else { continue }
                    let a = positions[ia], b = positions[ib]
                    let delta = b - a
                    let distSq = simd_length_squared(delta)
                    let distance = distSq.squareRoot()
                    guard distance > 0.000001 else { continue }
                    let correction = delta * ((distance - edge.length) * stiffness / (distance * weight))
                    positions[ia] = a + correction * weightA
                    positions[ib] = b - correction * weightB
                }
            }
            return
        }
        torn += Self.solve(&edges, weights: weights, stiffness: stiffness, tearing: tearRatio, points: &positions)
    }

    private static func solve(_ edges: inout [ParticleEdge], weights: [Float], stiffness: Float, tearing: Float, points: inout [SIMD3<Float>]) -> Int {
        var torn = 0
        for i in edges.indices {
            let edge = edges[i]
            guard edge.intact else { continue }
            let ia = edge.a, ib = edge.b
            let weightA = weights[ia], weightB = weights[ib]
            let weight = weightA + weightB
            guard weight > 0 else { continue }
            let a = points[ia], b = points[ib]
            let delta = b - a
            let distSq = simd_length_squared(delta)
            let distance = distSq.squareRoot()
            guard distance > 0.000001 else { continue }
            if distance > edge.length * tearing {
                edges[i].tear()
                torn += 1
                continue
            }
            let correction = delta * ((distance - edge.length) * stiffness / (distance * weight))
            points[ia] = a + correction * weightA
            points[ib] = b - correction * weightB
        }
        return torn
    }

    private mutating func matchRing() {
        let center = self.center
        var cosine: Float = 0, sine: Float = 0
        let n = positions.count
        for i in 0..<n {
            let local = positions[i] - center
            let r = rest[i]
            cosine += local.x * r.x + local.y * r.y
            sine += r.x * local.y - r.y * local.x
        }
        let alignment = (cosine * cosine + sine * sine).squareRoot()
        guard alignment > 0.000001 else { return }
        let scale = min(max(alignment / restNorm, 0.5), 1.5) / alignment
        cosine *= scale
        sine *= scale
        let blend = stiffness * 0.18
        for i in 0..<n {
            let point = rest[i]
            let target = center + SIMD3(cosine * point.x - sine * point.y, sine * point.x + cosine * point.y, 0)
            positions[i] += (target - positions[i]) * blend
        }
    }

    private mutating func solvePressure(_ lambda: inout Float) {
        guard restMeasure > 0 else { return }
        let target = restMeasure * pressure
        let floor = restMeasure * minimumMeasure
        let normalizer = invRestMeasure
        let n = positions.count
        let current: Float
        var denominator: Float = 0
        let scale: Float
        if is3D {
            let origin = center
            let factor = normalizer / 6
            scale = factor
            for i in 0..<n { gradients[i] = .zero }
            var vol: Float = 0
            for f in triangles {
                let a = positions[f.x] - origin, b = positions[f.y] - origin, c = positions[f.z] - origin
                let bc = simd_cross(b, c)
                vol += simd_dot(a, bc)
                gradients[f.x] += bc
                gradients[f.y] += simd_cross(c, a)
                gradients[f.z] += simd_cross(a, b)
            }
            current = vol / 6
            var rawDenom: Float = 0
            for i in 0..<n { rawDenom += simd_length_squared(gradients[i]) }
            denominator = rawDenom * (factor * factor)
        } else {
            current = measure
            scale = 1
            let halfNorm = 0.5 * normalizer
            for i in 0..<n {
                let nextIdx = i + 1 == n ? 0 : i + 1
                let prevIdx = i == 0 ? n - 1 : i - 1
                let delta = positions[nextIdx] - positions[prevIdx]
                let g = SIMD3(delta.y, -delta.x, 0) * halfNorm
                gradients[i] = g
                denominator += g.x * g.x + g.y * g.y
            }
        }
        guard denominator > 0.000000001 else { return }
        let constraint = current - max(target, floor)
        let compliance = SoftStep.gasCompliance(current: current, rest: restMeasure, floor: floor, compressibility: compressibility)
        let alpha = compliance * denominator
        let correction = (-constraint * normalizer - alpha * lambda) / (denominator + alpha)
        lambda += correction
        let step = correction * scale
        for i in 0..<n { positions[i] += gradients[i] * step }
    }

    private mutating func packLanes() {
        let n = positions.count
        let blocks = (n + 3) >> 2
        if laneX.count != blocks {
            let nan4 = SIMD4<Float>(repeating: .nan)
            laneX = Array(repeating: nan4, count: blocks)
            laneY = Array(repeating: nan4, count: blocks)
            laneZ = Array(repeating: nan4, count: blocks)
        }
        var b = 0
        var i = 0
        while i + 3 < n {
            let p0 = positions[i], p1 = positions[i + 1], p2 = positions[i + 2], p3 = positions[i + 3]
            laneX[b] = SIMD4(p0.x, p1.x, p2.x, p3.x)
            laneY[b] = SIMD4(p0.y, p1.y, p2.y, p3.y)
            laneZ[b] = SIMD4(p0.z, p1.z, p2.z, p3.z)
            i += 4
            b += 1
        }
        if i < n {
            var vx = SIMD4<Float>(repeating: .nan)
            var vy = SIMD4<Float>(repeating: .nan)
            var vz = SIMD4<Float>(repeating: .nan)
            var lane = 0
            while i < n {
                let p = positions[i]
                vx[lane] = p.x
                vy[lane] = p.y
                vz[lane] = p.z
                i += 1
                lane += 1
            }
            laneX[b] = vx
            laneY[b] = vy
            laneZ[b] = vz
        }
    }

    private mutating func solveParticles() {
        if kind == .fluid { solveFluid(); return }
        let count = positions.count
        guard count > 1 else { return }
        packLanes()
        let blocks = laneX.count
        let diameter = radius * 2
        let reachSquared = diameter * diameter
        let reachSq4 = SIMD4<Float>(repeating: reachSquared)
        for i in 0..<(count - 1) {
            var pi = positions[i]
            var px = SIMD4<Float>(repeating: pi.x)
            var py = SIMD4<Float>(repeating: pi.y)
            var pz = SIMD4<Float>(repeating: pi.z)
            var j = i + 1
            let alignedEnd = min((j + 3) & ~3, count)
            while j < alignedEnd {
                let pj = positions[j]
                let delta = pj - pi
                let sq = simd_length_squared(delta)
                if sq < reachSquared {
                    let distance = sq.squareRoot()
                    let direction = distance > 0.000001 ? delta / distance : SIMD3<Float>(1, 0, 0)
                    let correction = direction * ((diameter - distance) * 0.42)
                    pi -= correction
                    let nj = pj + correction
                    positions[i] = pi
                    positions[j] = nj
                    laneX[i >> 2][i & 3] = pi.x
                    laneY[i >> 2][i & 3] = pi.y
                    laneZ[i >> 2][i & 3] = pi.z
                    laneX[j >> 2][j & 3] = nj.x
                    laneY[j >> 2][j & 3] = nj.y
                    laneZ[j >> 2][j & 3] = nj.z
                    px = SIMD4<Float>(repeating: pi.x)
                    py = SIMD4<Float>(repeating: pi.y)
                    pz = SIMD4<Float>(repeating: pi.z)
                }
                j += 1
            }
            var block = j >> 2
            while block < blocks {
                let dx = laneX[block] - px
                let dy = laneY[block] - py
                let dz = laneZ[block] - pz
                let d2 = dx * dx + dy * dy + dz * dz
                if any(d2 .< reachSq4) {
                    let base = block << 2
                    let end = min(base + 4, count)
                    for jj in base..<end {
                        let pj = positions[jj]
                        let delta = pj - pi
                        let sq = simd_length_squared(delta)
                        if sq < reachSquared {
                            let distance = sq.squareRoot()
                            let direction = distance > 0.000001 ? delta / distance : SIMD3<Float>(1, 0, 0)
                            let correction = direction * ((diameter - distance) * 0.42)
                            pi -= correction
                            let nj = pj + correction
                            positions[i] = pi
                            positions[jj] = nj
                            laneX[i >> 2][i & 3] = pi.x
                            laneY[i >> 2][i & 3] = pi.y
                            laneZ[i >> 2][i & 3] = pi.z
                            laneX[block][jj & 3] = nj.x
                            laneY[block][jj & 3] = nj.y
                            laneZ[block][jj & 3] = nj.z
                            px = SIMD4<Float>(repeating: pi.x)
                            py = SIMD4<Float>(repeating: pi.y)
                            pz = SIMD4<Float>(repeating: pi.z)
                        }
                    }
                }
                block += 1
            }
        }
    }

    private mutating func solveFluid() {
        let count = positions.count
        let diameter = radius * 2
        let reach = diameter * 1.7
        let reachSquared = reach * reach
        if density.count != count { density = Array(repeating: 1, count: count) }
        else { for i in 0..<count { density[i] = 1 } }
        neighbors.removeAll(keepingCapacity: true)
        packLanes()
        let blocks = laneX.count
        let reachSq4 = SIMD4<Float>(repeating: reachSquared)
        for i in 0..<count {
            if neighbors.count >= Self.maxEdges { break }
            let pi = positions[i]
            let px = SIMD4<Float>(repeating: pi.x)
            let py = SIMD4<Float>(repeating: pi.y)
            let pz = SIMD4<Float>(repeating: pi.z)
            var j = i + 1
            let alignedEnd = min((j + 3) & ~3, count)
            while j < alignedEnd {
                let squared = simd_distance_squared(positions[j], pi)
                if squared < reachSquared {
                    let weight = 1 - squared / reachSquared
                    let kernel = weight * weight * weight
                    density[i] += kernel
                    density[j] += kernel
                    neighbors.append(SIMD2(i, j))
                    if neighbors.count >= Self.maxEdges { break }
                }
                j += 1
            }
            if neighbors.count >= Self.maxEdges { break }
            var block = j >> 2
            while block < blocks {
                let dx = laneX[block] - px
                let dy = laneY[block] - py
                let dz = laneZ[block] - pz
                let d2 = dx * dx + dy * dy + dz * dz
                let mask = d2 .< reachSq4
                if any(mask) {
                    let base = block << 2
                    for lane in 0..<4 where mask[lane] {
                        let jj = base + lane
                        let weight = 1 - d2[lane] / reachSquared
                        let kernel = weight * weight * weight
                        density[i] += kernel
                        density[jj] += kernel
                        neighbors.append(SIMD2(i, jj))
                        if neighbors.count >= Self.maxEdges { break }
                    }
                    if neighbors.count >= Self.maxEdges { break }
                }
                block += 1
            }
        }
        for pair in neighbors {
            let delta = positions[pair.y] - positions[pair.x]
            let distance = simd_length(delta)
            guard distance < reach else { continue }
            let direction = distance > 0.000001 ? delta / distance : SIMD3<Float>(1, 0, 0)
            let weight = 1 - distance / reach
            let pressure = min(max(density[pair.x] + density[pair.y] - 3.2, 0), 2)
            let repel = max(diameter * 0.7 - distance, 0) * 0.38 + pressure * weight * diameter * 0.095
            let cohesion = weight * min(distance / diameter, 1) * diameter * 0.028
            let correction = direction * (repel - cohesion)
            positions[pair.x] -= correction
            positions[pair.y] += correction
        }
    }
}

extension ParticleBody {
    public mutating func rotate(by rotation: simd_quatf, around center: SIMD3<Float>) {
        for i in positions.indices {
            positions[i] = center + rotation.act(positions[i] - center)
            previous[i] = positions[i]
        }
    }

    public var activeTriangles: [SIMD3<Int>] {
        guard kind == .cloth else { return triangles }
        let broken = Set(edges.lazy.filter { !$0.intact }.map { SIMD2($0.a, $0.b) })
        guard !broken.isEmpty else { return triangles }
        func present(_ a: Int, _ b: Int) -> Bool { !broken.contains(SIMD2(min(a, b), max(a, b))) }
        return triangles.filter { present($0.x, $0.y) && present($0.y, $0.z) && present($0.z, $0.x) }
    }

    public func raycast(from origin: SIMD3<Float>, to end: SIMD3<Float>) -> (fraction: Float, normal: SIMD3<Float>)? {
        let delta = end - origin
        let magnitude = simd_length_squared(delta)
        guard magnitude > 0.00000001 else { return nil }
        var fraction: Float = 1
        var normal = SIMD3<Float>.zero
        if is3D && !triangles.isEmpty {
            for face in activeTriangles {
                let a = positions[face.x], u = positions[face.y] - a, v = positions[face.z] - a
                let p = simd_cross(delta, v)
                let determinant = simd_dot(u, p)
                guard abs(determinant) > 0.0000001 else { continue }
                let offset = origin - a
                let s = simd_dot(offset, p) / determinant
                let q = simd_cross(offset, u)
                let t = simd_dot(delta, q) / determinant
                let hit = simd_dot(v, q) / determinant
                if s >= 0, t >= 0, s + t <= 1, hit >= 0, hit < fraction {
                    fraction = hit
                    normal = simd_normalize(simd_cross(u, v))
                }
            }
        } else if kind == .soft {
            for i in positions.indices {
                let a = positions[i], edge = positions[(i + 1) % positions.count] - a
                let det = simd_cross(delta, edge).z
                guard abs(det) > 0.0000001 else { continue }
                let hit = simd_cross(a - origin, edge).z / det
                let along = simd_cross(a - origin, delta).z / det
                if along >= 0, along <= 1, hit >= 0, hit < fraction {
                    fraction = hit
                    normal = simd_normalize(SIMD3(edge.y, -edge.x, 0))
                }
            }
        } else {
            for p in positions {
                let offset = origin - p
                let b = simd_dot(offset, delta)
                let discriminant = b * b - magnitude * (simd_length_squared(offset) - radius * radius)
                guard discriminant >= 0 else { continue }
                let hit = (-b - discriminant.squareRoot()) / magnitude
                if hit >= 0, hit < fraction {
                    fraction = hit
                    normal = (origin + hit * delta - p) / radius
                }
            }
            let ray = SIMD3<Double>(end) - SIMD3<Double>(origin), reach = Double(radius)
            for edge in edges where edge.intact && (!is3D || edge.b == edge.a + 1) {
                let a = SIMD3<Double>(positions[edge.a]), axis = SIMD3<Double>(positions[edge.b]) - a
                let axisSquared = (axis * axis).sum()
                guard axisSquared > 0 else { continue }
                let offset = SIMD3<Double>(origin) - a
                let start = offset - axis * ((offset * axis).sum() / axisSquared)
                let across = ray - axis * ((ray * axis).sum() / axisSquared)
                let speedSquared = (across * across).sum()
                guard speedSquared > 0 else { continue }
                let closest = -(start * across).sum() / speedSquared
                let nearest = start + closest * across
                let depthSquared = reach * reach - (nearest * nearest).sum()
                guard depthSquared >= 0 else { continue }
                let back = (depthSquared / speedSquared).squareRoot()
                let hit = closest - back
                let along = ((offset + hit * ray) * axis).sum() / axisSquared
                if hit >= 0, Float(hit) <= fraction, along >= 0, along <= 1 {
                    fraction = Float(hit)
                    normal = SIMD3<Float>((nearest - back * across) / reach)
                }
            }
        }
        return fraction < 1 ? (fraction, simd_dot(normal, delta) > 0 ? -normal : normal) : nil
    }
}
