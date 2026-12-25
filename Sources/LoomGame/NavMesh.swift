import Foundation
import LoomSIMD

public final class LoomNavMesh {
    public static let maxPolygons = 4096, maxPolygonPoints = 16
    static let maxCoordinate: Float = 1e7
    static let maxGridCells = 1 << 16
    static let maxGridEntries = 1 << 21
    static let maxPairChecks = 1 << 24
    static let minNormalY: Float = 0.01

    public let climb: Float
    public let weld: Float

    private struct Polygon {
        var centroid: SIMD3<Float>
        var normal: SIMD3<Float>
        var low: SIMD2<Float>
        var high: SIMD2<Float>
        var firstVertex: Int32
        var endVertex: Int32
    }

    private struct NavHeap {
        private var nodes: [Int32] = []
        private var scores: [Float] = []

        var isEmpty: Bool { nodes.isEmpty }
        var capacity: Int { nodes.capacity }

        mutating func reserve(_ n: Int) {
            nodes.reserveCapacity(n)
            scores.reserveCapacity(n)
        }

        mutating func removeAll() {
            nodes.removeAll(keepingCapacity: true)
            scores.removeAll(keepingCapacity: true)
        }

        @inline(__always)
        private mutating func siftUp(from start: Int, node: Int32, score: Float, positions: inout [Int32]) {
            var child = start
            while child > 0 {
                let parent = (child - 1) >> 2
                let pScore = scores[parent]
                if score < pScore {
                    let pNode = nodes[parent]
                    nodes[child] = pNode
                    scores[child] = pScore
                    positions[Int(pNode)] = Int32(child)
                    child = parent
                } else {
                    break
                }
            }
            nodes[child] = node
            scores[child] = score
            positions[Int(node)] = Int32(child)
        }

        @inline(__always)
        private mutating func siftDown(from start: Int, node: Int32, score: Float, positions: inout [Int32]) {
            let count = nodes.count
            var index = start
            while true {
                let first = (index << 2) + 1
                if first >= count { break }
                let best: Int
                let bestScore: Float
                if first + 3 < count {
                    let s0 = scores[first], s1 = scores[first + 1], s2 = scores[first + 2], s3 = scores[first + 3]
                    let b01 = s1 < s0 ? first + 1 : first
                    let m01 = s1 < s0 ? s1 : s0
                    let b23 = s3 < s2 ? first + 3 : first + 2
                    let m23 = s3 < s2 ? s3 : s2
                    best = m23 < m01 ? b23 : b01
                    bestScore = m23 < m01 ? m23 : m01
                } else {
                    var b = first
                    var bs = scores[first]
                    var c = first + 1
                    while c < count {
                        let s = scores[c]
                        if s < bs { bs = s; b = c }
                        c += 1
                    }
                    best = b
                    bestScore = bs
                }
                if bestScore < score {
                    let bNode = nodes[best]
                    nodes[index] = bNode
                    scores[index] = bestScore
                    positions[Int(bNode)] = Int32(index)
                    index = best
                } else {
                    break
                }
            }
            nodes[index] = node
            scores[index] = score
            positions[Int(node)] = Int32(index)
        }

        @inline(__always)
        mutating func push(node: Int32, score: Float, positions: inout [Int32]) {
            let index = nodes.count
            nodes.append(node)
            scores.append(score)
            siftUp(from: index, node: node, score: score, positions: &positions)
        }

        @inline(__always)
        mutating func update(node: Int32, score: Float, positions: inout [Int32]) {
            let index = Int(positions[Int(node)])
            let oldScore = scores[index]
            if score < oldScore {
                siftUp(from: index, node: node, score: score, positions: &positions)
            } else if score > oldScore {
                siftDown(from: index, node: node, score: score, positions: &positions)
            }
        }

        @inline(__always)
        mutating func pop(positions: inout [Int32]) -> Int32 {
            let topNode = nodes[0]
            let lastIndex = nodes.count - 1
            let lastNode = nodes[lastIndex]
            let lastScore = scores[lastIndex]
            nodes.removeLast()
            scores.removeLast()
            if lastIndex > 0 {
                siftDown(from: 0, node: lastNode, score: lastScore, positions: &positions)
            }
            return topNode
        }
    }

    private let vertices: [SIMD3<Float>]
    private let polygons: [Polygon]
    private let grid: Grid

    private let linkFirst: [Int32]
    private let linkTarget: [Int32]
    private let linkSource: [Int32]
    private let linkMid: [SIMD3<Float>]
    let linkLeft: [SIMD3<Float>]
    let linkRight: [SIMD3<Float>]
    private let components: [UInt16]

    private var heap = NavHeap()
    private var visitState: [UInt32]
    private var visitCost: [Float]
    private var visitParent: [Int32]
    private var visitHeapPos: [Int32]
    private var visitEntry: [SIMD3<Float>]
    private var searchGeneration: UInt32 = 0
    private var visitStamps: [UInt32]
    private var visitGeneration: UInt32 = 0
    private var chain: [Int32] = []
    private var portalLefts: [SIMD3<Float>] = []
    private var portalRights: [SIMD3<Float>] = []

    public var polygonCount: Int { polygons.count }
    public var portalCount: Int { linkTarget.count / 2 }

    public init(polygons: [[SIMD3<Float>]], climb: Float = 0.35, weld: Float = 0.01) {
        self.climb = climb.isFinite ? max(0, min(climb, 1e6)) : 0.35
        self.weld = weld.isFinite ? max(0, min(weld, 1e3)) : 0.01
        (self.polygons, vertices) = Self.admitted(polygons)
        grid = Grid(self.polygons, weld: self.weld)
        let portals = Self.portals(between: self.polygons, vertices: vertices, grid: grid, climb: self.climb, weld: self.weld)
        let count = self.polygons.count
        (linkFirst, linkTarget, linkSource, linkMid, linkLeft, linkRight) = Self.linked(portals, polygonCount: count)
        chain.reserveCapacity(count + 1)
        components = Self.connected(linkFirst: linkFirst, linkTarget: linkTarget, pending: &chain)
        visitState = [UInt32](repeating: 0, count: count)
        visitCost = [Float](repeating: 0, count: count)
        visitParent = [Int32](repeating: -1, count: count)
        visitHeapPos = [Int32](repeating: 0, count: count)
        visitEntry = [SIMD3<Float>](repeating: .zero, count: count)
        visitStamps = [UInt32](repeating: 0, count: count)
        portalLefts.reserveCapacity(count + 2)
        portalRights.reserveCapacity(count + 2)
        heap.reserve(count + 16)
    }

    var scratchCapacities: [Int] {
        [heap.capacity, chain.capacity, portalLefts.capacity, portalRights.capacity, visitState.capacity]
    }

    @inline(__always)
    static func orient(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float {
        (b.z - a.z) * (c.x - a.x) - (b.x - a.x) * (c.z - a.z)
    }

    @inline(__always)
    static func flatDistanceSquared(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let dx = a.x - b.x, dz = a.z - b.z
        return dx * dx + dz * dz
    }

    private static func admitted(_ input: [[SIMD3<Float>]]) -> ([Polygon], [SIMD3<Float>]) {
        let cap = min(input.count, maxPolygons)
        var polygons: [Polygon] = [], vertices: [SIMD3<Float>] = []
        polygons.reserveCapacity(cap)
        vertices.reserveCapacity(cap * 4)
        var points = [SIMD3<Float>](repeating: .zero, count: maxPolygonPoints)
        for polygon in input {
            if polygons.count >= maxPolygons { break }
            guard polygon.count >= 3, polygon.count <= maxPolygonPoints else { continue }
            guard polygon.allSatisfy({ abs($0.x) <= maxCoordinate && abs($0.y) <= maxCoordinate && abs($0.z) <= maxCoordinate }) else { continue }
            var count = 0
            for point in polygon {
                if count > 0 && simd_distance_squared(points[count - 1], point) <= 1e-12 { continue }
                points[count] = point
                count += 1
            }
            while count > 1 && simd_distance_squared(points[count - 1], points[0]) <= 1e-12 { count -= 1 }
            guard count >= 3 else { continue }

            let origin = points[0]
            var normal = SIMD3<Float>.zero
            var b = SIMD3<Float>.zero
            for index in 1...count {
                let a = b
                b = (index < count ? points[index] : origin) - origin
                normal.x += (a.y - b.y) * (a.z + b.z)
                normal.y += (a.z - b.z) * (a.x + b.x)
                normal.z += (a.x - b.x) * (a.y + b.y)
            }
            let length = simd_length(normal)
            guard length.isFinite, length > 1e-10 else { continue }
            normal /= length
            guard abs(normal.y) >= minNormalY else { continue }
            if normal.y < 0 {
                var low = 0, high = count - 1
                while low < high {
                    points.swapAt(low, high)
                    low += 1
                    high -= 1
                }
                normal = -normal
            }

            var convex = true
            for index in 0..<count {
                let a = points[index], b = points[index + 1 < count ? index + 1 : 0]
                let c = points[index + 2 < count ? index + 2 : index + 2 - count]
                let turn = orient(a, b, c)
                if turn < 0 {
                    let scale = flatDistanceSquared(a, b) * flatDistanceSquared(b, c)
                    if turn * turn > 1e-8 * scale {
                        convex = false
                        break
                    }
                }
            }
            guard convex else { continue }

            var centroid = SIMD3<Float>.zero
            var low = SIMD2<Float>(repeating: .infinity)
            var high = SIMD2<Float>(repeating: -.infinity)
            for index in 0..<count {
                let point = points[index]
                vertices.append(point)
                centroid += point
                low = simd_min(low, SIMD2(point.x, point.z))
                high = simd_max(high, SIMD2(point.x, point.z))
            }
            centroid /= Float(count)
            polygons.append(Polygon(centroid: centroid, normal: normal, low: low, high: high,
                                    firstVertex: Int32(vertices.count - count), endVertex: Int32(vertices.count)))
        }
        return (polygons, vertices)
    }

    private struct Grid {
        var originX: Float = 0, originZ: Float = 0, cell: Float = 1, invCell: Float = 1
        var cellsX = 1, cellsZ = 1
        var first: [Int32] = [0, 0]
        var polygons: [Int32] = []

        @inline(__always)
        func column(_ x: Float) -> Int {
            let value = (x - originX) * invCell
            if !(value >= 1) { return 0 }
            return value >= Float(cellsX - 1) ? cellsX - 1 : Int(value)
        }

        @inline(__always)
        func row(_ z: Float) -> Int {
            let value = (z - originZ) * invCell
            if !(value >= 1) { return 0 }
            return value >= Float(cellsZ - 1) ? cellsZ - 1 : Int(value)
        }

        private mutating func configure(cell: Float, low: SIMD2<Float>, high: SIMD2<Float>) {
            var size = cell
            while true {
                let columns = max(1, Int(min(((high.x - low.x) / size).rounded(.up), 1e6)))
                let rows = max(1, Int(min(((high.y - low.y) / size).rounded(.up), 1e6)))
                if columns * rows <= maxGridCells {
                    cellsX = columns
                    cellsZ = rows
                    self.cell = size
                    self.invCell = 1 / size
                    return
                }
                size *= 1.5
            }
        }

        private func entryCount(_ polygons: [Polygon], margin: Float) -> Int {
            var total = 0
            for polygon in polygons {
                let spanX = column(polygon.high.x + margin) - column(polygon.low.x - margin) + 1
                let spanZ = row(polygon.high.y + margin) - row(polygon.low.y - margin) + 1
                total += spanX * spanZ * (Int(polygon.endVertex - polygon.firstVertex) + 1)
            }
            return total
        }

        init(_ polygons: [Polygon], weld: Float) {
            let count = polygons.count
            guard count > 0 else { return }
            var low = SIMD2<Float>(repeating: .infinity)
            var high = SIMD2<Float>(repeating: -.infinity)
            var extent: Float = 0
            for polygon in polygons {
                low = simd_min(low, polygon.low)
                high = simd_max(high, polygon.high)
                let size = polygon.high - polygon.low
                extent += max(size.x, size.y)
            }
            let margin = weld + 1e-3
            low -= SIMD2(repeating: margin)
            high += SIMD2(repeating: margin)
            originX = low.x
            originZ = low.y
            let span = max(high.x - low.x, high.y - low.y)
            let average = extent / Float(count)
            configure(cell: max(average, span / 1024, 1e-3), low: low, high: high)
            while entryCount(polygons, margin: weld) > maxGridEntries && cellsX * cellsZ > 1 {
                configure(cell: cell * 2, low: low, high: high)
            }

            let ranges = polygons.map { SIMD4(Int32(column($0.low.x)), Int32(row($0.low.y)), Int32(column($0.high.x)), Int32(row($0.high.y))) }
            (first, self.polygons) = sorted(ranges)
        }

        func sorted(_ ranges: [SIMD4<Int32>]) -> (first: [Int32], entries: [Int32]) {
            var first = [Int32](repeating: 0, count: cellsX * cellsZ + 1)
            for range in ranges {
                for z in Int(range.y)...Int(range.w) {
                    for x in Int(range.x)...Int(range.z) { first[z * cellsX + x + 1] += 1 }
                }
            }
            for index in 1..<first.count { first[index] += first[index - 1] }
            var fill = first
            var entries = [Int32](repeating: 0, count: Int(first[first.count - 1]))
            for (item, range) in ranges.enumerated() {
                for z in Int(range.y)...Int(range.w) {
                    for x in Int(range.x)...Int(range.z) {
                        let slot = fill[z * cellsX + x]
                        fill[z * cellsX + x] = slot + 1
                        entries[Int(slot)] = Int32(item)
                    }
                }
            }
            return (first, entries)
        }
    }

    private struct Edge {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var polygon: Int32
        var column: Int32
        var row: Int32
    }

    private struct Portal {
        var left: SIMD3<Float>
        var right: SIMD3<Float>
        var source: Int32
        var target: Int32
    }

    private static func portals(between polygons: [Polygon], vertices: [SIMD3<Float>], grid: Grid, climb: Float, weld: Float) -> [Portal] {
        var portals: [Portal] = []
        guard polygons.count > 1 else { return portals }
        var edges: [Edge] = [], ranges: [SIMD4<Int32>] = []
        edges.reserveCapacity(vertices.count)
        ranges.reserveCapacity(vertices.count)
        for (index, polygon) in polygons.enumerated() {
            let begin = Int(polygon.firstVertex), end = Int(polygon.endVertex)
            for edge in begin..<end {
                let a = vertices[edge], b = vertices[edge + 1 < end ? edge + 1 : begin]
                let range = SIMD4(Int32(grid.column(min(a.x, b.x) - weld)), Int32(grid.row(min(a.z, b.z) - weld)),
                                  Int32(grid.column(max(a.x, b.x) + weld)), Int32(grid.row(max(a.z, b.z) + weld)))
                edges.append(Edge(a: a, b: b, polygon: Int32(index), column: range.x, row: range.y))
                ranges.append(range)
            }
        }
        let (first, entries) = grid.sorted(ranges)

        var checks = 0
        for z in 0..<grid.cellsZ {
            for x in 0..<grid.cellsX {
                let begin = Int(first[z * grid.cellsX + x]), end = Int(first[z * grid.cellsX + x + 1])
                if end - begin < 2 { continue }
                for i in begin..<(end - 1) {
                    let edge = edges[Int(entries[i])]
                    let direction = SIMD2(Double(edge.b.x) - Double(edge.a.x), Double(edge.b.z) - Double(edge.a.z))
                    let length = simd_length(direction)
                    for j in (i + 1)..<end {
                        checks += 1
                        if checks > maxPairChecks { return portals }
                        let other = edges[Int(entries[j])]
                        if other.polygon == edge.polygon { continue }
                        if max(edge.column, other.column) != Int32(x) || max(edge.row, other.row) != Int32(z) { continue }
                        guard let (left, right) = portal(edge.a, edge.b, other.a, other.b, length: length, direction: direction,
                                                         climb: Double(climb), tolerance: Double(weld)) else { continue }
                        portals.append(Portal(left: left, right: right, source: edge.polygon, target: other.polygon))
                    }
                }
            }
        }
        return portals
    }

    private static func linked(_ portals: [Portal], polygonCount: Int) -> ([Int32], [Int32], [Int32], [SIMD3<Float>], [SIMD3<Float>], [SIMD3<Float>]) {
        var first = [Int32](repeating: 0, count: polygonCount + 1)
        for portal in portals {
            first[Int(portal.source) + 1] += 1
            first[Int(portal.target) + 1] += 1
        }
        for index in 0..<polygonCount { first[index + 1] += first[index] }
        var cursor = first
        let total = portals.count * 2
        var targets = [Int32](repeating: 0, count: total)
        var sources = [Int32](repeating: 0, count: total)
        var mids = [SIMD3<Float>](repeating: .zero, count: total)
        var lefts = [SIMD3<Float>](repeating: .zero, count: total)
        var rights = lefts
        for portal in portals {
            let src = Int(portal.source), dst = Int(portal.target)
            let there = Int(cursor[src]), back = Int(cursor[dst])
            cursor[src] += 1
            cursor[dst] += 1
            let mid = (portal.left + portal.right) * 0.5
            targets[there] = portal.target
            sources[there] = portal.source
            mids[there] = mid
            targets[back] = portal.source
            sources[back] = portal.target
            mids[back] = mid
            lefts[there] = portal.left
            rights[there] = portal.right
            lefts[back] = portal.right
            rights[back] = portal.left
        }
        return (first, targets, sources, mids, lefts, rights)
    }

    private static func connected(linkFirst: [Int32], linkTarget: [Int32], pending: inout [Int32]) -> [UInt16] {
        var components = [UInt16](repeating: .max, count: linkFirst.count - 1)
        var remaining = components.count
        for start in 0..<components.count where components[start] == .max {
            let component = UInt16(start)
            components[start] = component
            remaining -= 1
            pending.append(Int32(start))
            while remaining > 0, let vertex = pending.popLast() {
                let polygon = Int(vertex)
                for link in Int(linkFirst[polygon])..<Int(linkFirst[polygon + 1]) {
                    let next = linkTarget[link]
                    if components[Int(next)] == .max {
                        components[Int(next)] = component
                        remaining -= 1
                        pending.append(next)
                    }
                }
            }
        }
        pending.removeAll(keepingCapacity: true)
        return components
    }

    @inline(__always)
    private static func portal(_ a1: SIMD3<Float>, _ b1: SIMD3<Float>, _ a2: SIMD3<Float>, _ b2: SIMD3<Float>,
                               length: Double, direction: SIMD2<Double>, climb limit: Double, tolerance: Double) -> (left: SIMD3<Float>, right: SIMD3<Float>)? {
        let offsetA = SIMD2(Double(a2.x) - Double(a1.x), Double(a2.z) - Double(a1.z))
        let offsetB = SIMD2(Double(b2.x) - Double(a1.x), Double(b2.z) - Double(a1.z))
        let distanceA = direction.x * offsetA.y - direction.y * offsetA.x
        let distanceB = direction.x * offsetB.y - direction.y * offsetB.x
        guard abs(distanceA) <= tolerance * length, abs(distanceB) <= tolerance * length else { return nil }
        if a1 == b2 && b1 == a2 { return (b1, a1) }
        guard length > max(tolerance, 1e-6) else { return nil }
        let lengthSquared = simd_length_squared(direction)
        let projectionA = simd_dot(direction, offsetA) / lengthSquared
        let projectionB = simd_dot(direction, offsetB) / lengthSquared
        let start = max(0, projectionB), end = min(1, projectionA)
        guard (end - start) * length > tolerance else { return nil }

        func heights(_ t: Double) -> (Double, Double) {
            let u = (t - projectionB) / (projectionA - projectionB)
            let first = Double(a1.y) + (Double(b1.y) - Double(a1.y)) * t
            let second = Double(b2.y) + (Double(a2.y) - Double(b2.y)) * u
            return (first, second)
        }
        let (startFirst, startSecond) = heights(start)
        let (endFirst, endSecond) = heights(end)
        let gap = startFirst - startSecond
        let change = (endFirst - endSecond) - gap
        var low = start, high = end
        if change == 0 {
            guard abs(gap) <= limit else { return nil }
        } else {
            let lower = (-limit - gap) / change
            let upper = (limit - gap) / change
            low = start + (end - start) * max(0, min(lower, upper))
            high = start + (end - start) * min(1, max(lower, upper))
            guard (high - low) * length > tolerance else { return nil }
        }
        func point(_ t: Double) -> SIMD3<Float> {
            let (first, second) = heights(t)
            return SIMD3(Float(Double(a1.x) + direction.x * t), Float(max(first, second)),
                         Float(Double(a1.z) + direction.y * t))
        }
        let left = point(high), right = point(low)
        guard flatDistanceSquared(left, right) > 0 else { return nil }
        return (left, right)
    }

    public func centroid(_ polygon: Int) -> SIMD3<Float> {
        guard polygon >= 0, polygon < polygonCount else { return .zero }
        return polygons[polygon].centroid
    }

    public func neighbours(of polygon: Int) -> Range<Int> {
        guard polygon >= 0, polygon < polygonCount else { return 0..<0 }
        return Int(linkFirst[polygon])..<Int(linkFirst[polygon + 1])
    }

    public func height(of polygon: Int, x: Float, z: Float) -> Float {
        guard polygon >= 0, polygon < polygonCount else { return 0 }
        let normal = polygons[polygon].normal, center = polygons[polygon].centroid
        return center.y - (normal.x * (x - center.x) + normal.z * (z - center.z)) / normal.y
    }

    func contains(_ polygon: Int, x: Float, z: Float) -> Bool {
        let shape = polygons[polygon]
        let slack: Float = 1e-4
        if x < shape.low.x - slack || x > shape.high.x + slack || z < shape.low.y - slack || z > shape.high.y + slack { return false }
        let point = SIMD3<Float>(x, 0, z)
        var b = vertices[Int(shape.endVertex) - 1]
        for index in Int(shape.firstVertex)..<Int(shape.endVertex) {
            let a = b
            b = vertices[index]
            let turn = Self.orient(a, b, point)
            if turn < 0 && turn * turn > 1e-8 * Self.flatDistanceSquared(a, b) { return false }
        }
        return true
    }

    public func polygon(at point: SIMD3<Float>, maxDistance: Float = .infinity) -> Int? {
        guard polygonCount > 0, point.x.isFinite, point.y.isFinite, point.z.isFinite, maxDistance >= 0 else { return nil }
        let x = (point.x - grid.originX) / grid.cell
        let z = (point.z - grid.originZ) / grid.cell
        guard x >= 0, z >= 0, x < Float(grid.cellsX), z < Float(grid.cellsZ) else { return nil }
        let cellIndex = Int(z) * grid.cellsX + Int(x)
        var best = -1
        var bestDistance = maxDistance
        for entry in Int(grid.first[cellIndex])..<Int(grid.first[cellIndex + 1]) {
            let candidate = Int(grid.polygons[entry])
            guard contains(candidate, x: point.x, z: point.z) else { continue }
            let distance = abs(point.y - height(of: candidate, x: point.x, z: point.z))
            if distance < bestDistance || (distance == bestDistance && (best < 0 || candidate < best)) {
                best = candidate
                bestDistance = distance
            }
        }
        return best >= 0 ? best : nil
    }

    func closestPoint(on polygon: Int, to point: SIMD3<Float>) -> SIMD3<Float> {
        let shape = polygons[polygon]
        let normal = shape.normal, center = shape.centroid
        let projected = point - normal * simd_dot(normal, point - center)
        if contains(polygon, x: projected.x, z: projected.z) {
            return SIMD3(projected.x, height(of: polygon, x: projected.x, z: projected.z), projected.z)
        }
        let begin = Int(shape.firstVertex), end = Int(shape.endVertex)
        var best = vertices[begin]
        var bestDistance = Float.infinity
        var b = best
        for index in begin..<end {
            let a = b
            b = vertices[index + 1 < end ? index + 1 : begin]
            let edge = b - a
            let lengthSquared = simd_length_squared(edge)
            var t: Float = 0
            if lengthSquared > 0 { t = max(0, min(1, simd_dot(point - a, edge) / lengthSquared)) }
            let candidate = a + edge * t
            let distance = simd_distance_squared(candidate, point)
            if distance < bestDistance {
                bestDistance = distance
                best = candidate
            }
        }
        return best
    }

    public func nearest(_ point: SIMD3<Float>, maxDistance: Float = .infinity) -> (polygon: Int, point: SIMD3<Float>)? {
        guard polygonCount > 0, point.x.isFinite, point.y.isFinite, point.z.isFinite, maxDistance >= 0 else { return nil }
        if visitGeneration == UInt32.max {
            for index in 0..<visitStamps.count { visitStamps[index] = 0 }
            visitGeneration = 0
        }
        visitGeneration += 1
        let stamp = visitGeneration
        let limit = maxDistance * maxDistance
        let centerX = grid.column(point.x), centerZ = grid.row(point.z)
        var best = -1
        var bestPoint = SIMD3<Float>.zero
        var bestDistance = limit
        var stamps = visitStamps
        visitStamps = []
        defer { visitStamps = stamps }
        var radius = 0
        while true {
            let zLow = centerZ - radius, zHigh = centerZ + radius
            for z in max(0, zLow)...min(grid.cellsZ - 1, zHigh) {
                let edgeRow = z == zLow || z == zHigh
                var x = centerX - radius
                let xHigh = centerX + radius
                while x <= xHigh {
                    if x >= 0 && x < grid.cellsX {
                        let cellIndex = z * grid.cellsX + x
                        for entry in Int(grid.first[cellIndex])..<Int(grid.first[cellIndex + 1]) {
                            let candidate = Int(grid.polygons[entry])
                            if stamps[candidate] == stamp { continue }
                            stamps[candidate] = stamp
                            let low = polygons[candidate].low, high = polygons[candidate].high
                            let gapX = max(0, low.x - point.x, point.x - high.x)
                            let gapZ = max(0, low.y - point.z, point.z - high.y)
                            let flat = gapX * gapX + gapZ * gapZ
                            if flat > bestDistance || (best >= 0 && flat == bestDistance) { continue }
                            let closest = closestPoint(on: candidate, to: point)
                            let distance = simd_distance_squared(closest, point)
                            if distance < bestDistance || (distance == bestDistance && (best < 0 || candidate < best)) {
                                best = candidate
                                bestDistance = distance
                                bestPoint = closest
                            }
                        }
                    }
                    if edgeRow || x == xHigh {
                        x += 1
                    } else {
                        x = xHigh
                    }
                }
            }
            var bound = Float.infinity
            if centerX - radius > 0 {
                bound = min(bound, max(0, point.x - (grid.originX + Float(centerX - radius) * grid.cell)))
            }
            if centerX + radius < grid.cellsX - 1 {
                bound = min(bound, max(0, grid.originX + Float(centerX + radius + 1) * grid.cell - point.x))
            }
            if centerZ - radius > 0 {
                bound = min(bound, max(0, point.z - (grid.originZ + Float(centerZ - radius) * grid.cell)))
            }
            if centerZ + radius < grid.cellsZ - 1 {
                bound = min(bound, max(0, grid.originZ + Float(centerZ + radius + 1) * grid.cell - point.z))
            }
            if bound == .infinity { break }
            if bound * bound > bestDistance { break }
            radius += 1
        }
        return best >= 0 ? (best, bestPoint) : nil
    }

    public func findPath(from: SIMD3<Float>, to: SIMD3<Float>, into path: inout [SIMD3<Float>]) -> Bool {
        path.removeAll(keepingCapacity: true)
        guard let start = nearest(from), let goal = nearest(to) else { return false }
        if start.polygon == goal.polygon {
            path.append(start.point)
            path.append(goal.point)
            return true
        }
        guard components[start.polygon] == components[goal.polygon],
              search(from: start.polygon, startPoint: start.point, to: goal.polygon, goalPoint: goal.point) else { return false }
        funnel(start: start.point, goal: goal.point, into: &path)
        return true
    }

    private func search(from startPolygon: Int, startPoint: SIMD3<Float>, to goalPolygon: Int, goalPoint: SIMD3<Float>) -> Bool {
        if searchGeneration >= UInt32.max - 2 {
            for index in 0..<visitState.count { visitState[index] = 0 }
            searchGeneration = 0
        }
        searchGeneration += 2
        let openStamp = searchGeneration - 1
        let closeStamp = searchGeneration
        var state = self.visitState
        var costs = self.visitCost
        var parents = self.visitParent
        var positions = self.visitHeapPos
        var entries = self.visitEntry
        self.visitState = []
        self.visitCost = []
        self.visitParent = []
        self.visitHeapPos = []
        self.visitEntry = []
        var queue = NavHeap()
        swap(&queue, &heap)
        defer {
            self.visitState = state
            self.visitCost = costs
            self.visitParent = parents
            self.visitHeapPos = positions
            self.visitEntry = entries
            heap = queue
        }
        queue.removeAll()
        state[startPolygon] = openStamp
        costs[startPolygon] = 0
        parents[startPolygon] = -1
        entries[startPolygon] = startPoint
        queue.push(node: Int32(startPolygon), score: simd_distance(startPoint, goalPoint), positions: &positions)
        let linkFirst = self.linkFirst
        let linkTarget = self.linkTarget
        let linkMid = self.linkMid
        var found = false
        while !queue.isEmpty {
            let current = Int(queue.pop(positions: &positions))
            state[current] = closeStamp
            if current == goalPolygon {
                found = true
                break
            }
            let nodeCost = costs[current]
            let position = entries[current]
            let begin = Int(linkFirst[current])
            let end = Int(linkFirst[current + 1])
            for index in begin..<end {
                let target = linkTarget[index]
                let next = Int(target)
                let nextState = state[next]
                if nextState == closeStamp { continue }
                let mid = linkMid[index]
                if nextState != openStamp {
                    var nextCost = nodeCost + simd_distance(position, mid)
                    let score = nextCost + simd_distance(mid, goalPoint)
                    if next == goalPolygon { nextCost = score }
                    state[next] = openStamp
                    costs[next] = nextCost
                    parents[next] = Int32(index)
                    entries[next] = mid
                    queue.push(node: target, score: score, positions: &positions)
                } else {
                    let limit = costs[next]
                    let gap = limit - nodeCost
                    if gap <= 0 { continue }
                    let d2 = simd_distance_squared(position, mid)
                    if d2 > gap * gap { continue }
                    var nextCost = nodeCost + d2.squareRoot()
                    if !(nextCost < limit) { continue }
                    let score = nextCost + simd_distance(mid, goalPoint)
                    if next == goalPolygon {
                        if !(score < limit) { continue }
                        nextCost = score
                    }
                    costs[next] = nextCost
                    parents[next] = Int32(index)
                    entries[next] = mid
                    queue.update(node: target, score: score, positions: &positions)
                }
            }
        }
        guard found else { return false }
        chain.removeAll(keepingCapacity: true)
        var current = goalPolygon
        var steps = 0
        while current != startPolygon && steps <= polygonCount {
            let link = parents[current]
            if link < 0 { return false }
            chain.append(link)
            current = Int(linkSource[Int(link)])
            steps += 1
        }
        guard current == startPolygon else { return false }
        chain.reverse()
        return true
    }

    @inline(__always)
    private static func same(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
        flatDistanceSquared(a, b) < 1e-12
    }

    private func funnel(start: SIMD3<Float>, goal: SIMD3<Float>, into path: inout [SIMD3<Float>]) {
        var lefts = portalLefts, rights = portalRights
        portalLefts = []; portalRights = []
        defer { portalLefts = lefts; portalRights = rights }
        lefts.removeAll(keepingCapacity: true)
        rights.removeAll(keepingCapacity: true)
        lefts.append(start)
        rights.append(start)
        for link in chain {
            lefts.append(linkLeft[Int(link)])
            rights.append(linkRight[Int(link)])
        }
        lefts.append(goal)
        rights.append(goal)

        let count = lefts.count
        path.append(start)
        var apex = start, left = start, right = start
        var apexIndex = 0, leftIndex = 0, rightIndex = 0
        var index = 1
        var budget = count * count + 16
        while index < count && budget > 0 {
            budget -= 1
            let nextLeft = lefts[index], nextRight = rights[index]
            if Self.orient(apex, right, nextRight) >= 0 {
                if Self.same(apex, right) || Self.orient(apex, left, nextRight) < 0 {
                    right = nextRight
                    rightIndex = index
                } else {
                    if !Self.same(path[path.count - 1], left) { path.append(left) }
                    apex = left
                    apexIndex = leftIndex
                    right = apex
                    rightIndex = apexIndex
                    index = apexIndex + 1
                    continue
                }
            }
            if Self.orient(apex, left, nextLeft) <= 0 {
                if Self.same(apex, left) || Self.orient(apex, right, nextLeft) > 0 {
                    left = nextLeft
                    leftIndex = index
                } else {
                    if !Self.same(path[path.count - 1], right) { path.append(right) }
                    apex = right
                    apexIndex = rightIndex
                    left = apex
                    leftIndex = apexIndex
                    index = apexIndex + 1
                    continue
                }
            }
            index += 1
        }
        if Self.same(path[path.count - 1], goal) && path.count > 1 {
            path[path.count - 1] = goal
        } else {
            path.append(goal)
        }
    }
}
