struct GLTFDracoWrap {
    private let low: Int
    private let high: Int

    init(_ reader: inout GLTFDracoReader) throws {
        low = Int(Int32(bitPattern: try reader.number(4)))
        high = Int(Int32(bitPattern: try reader.number(4)))
        guard low <= high else { throw GLTFDraco.damaged }
    }

    @inline(__always)
    func value(_ predicted: Int32, _ correction: Int32) -> Int32 {
        var value = min(max(Int(predicted), low), high) + Int(correction)
        if value > high { value -= 1 + high - low } else if value < low { value += 1 + high - low }
        return Int32(truncatingIfNeeded: value)
    }
}

struct GLTFDracoOctahedron {
    typealias Point = (s: Int, t: Int)

    let center: Int
    private let size: Int
    var limit: Int { size - 1 }

    init(bits: Int) throws {
        guard (2...30).contains(bits) else { throw GLTFDraco.damaged }
        size = 1 << bits - 1
        center = (size - 1) / 2
    }

    init(_ reader: inout GLTFDracoReader) throws {
        let largest = try reader.number(4)
        _ = try reader.number(4)
        try self.init(bits: 32 - largest.leadingZeroBitCount)
    }

    func value(_ predicted: Point, _ correction: Point) -> Point {
        var point = (s: predicted.s - center, t: predicted.t - center)
        let isInside = abs(point.s) + abs(point.t) <= center
        if !isInside { point = inverted(point) }
        let isBottomLeft = point.s == 0 ? point.t == 0 : point.s < 0 && point.t <= 0
        let turns = isBottomLeft ? 0 : Self.turns(point)
        point = Self.turned(point, turns)
        point = Self.turned((wrapped(point.s + correction.s), wrapped(point.t + correction.t)), (4 - turns) % 4)
        if !isInside { point = inverted(point) }
        return (point.s + center, point.t + center)
    }

    func point(_ x: Int, _ y: Int, _ z: Int) -> Point {
        var s = y + center, t = z + center
        if x < 0 {
            s = y < 0 ? abs(z) : limit - abs(z)
            t = z < 0 ? abs(y) : limit - abs(y)
        }
        if (s == 0 && (t == 0 || t == limit)) || (s == limit && t == 0) { return (limit, limit) }
        if s == 0, t > center { return (s, 2 * center - t) }
        if s == limit, t < center { return (s, 2 * center - t) }
        if t == limit, s < center { return (2 * center - s, t) }
        if t == 0, s > center { return (2 * center - s, t) }
        return (s, t)
    }

    func normal(_ point: Point) -> (Float, Float, Float) {
        let scale = 2 / Float(limit)
        var y = Float(point.s) * scale - 1, z = Float(point.t) * scale - 1
        let x = 1 - abs(y) - abs(z), fold = max(-x, 0)
        y += y < 0 ? fold : -fold
        z += z < 0 ? fold : -fold
        let square = x * x + y * y + z * z
        guard square >= 1e-6 else { return (0, 0, 0) }
        let factor = 1 / square.squareRoot()
        return (x * factor, y * factor, z * factor)
    }

    private func wrapped(_ value: Int) -> Int { value > center ? value - size : value < -center ? value + size : value }

    private func inverted(_ point: Point) -> Point {
        let signs: Point
        if point.s >= 0, point.t >= 0 {
            signs = (1, 1)
        } else if point.s <= 0, point.t <= 0 {
            signs = (-1, -1)
        } else {
            signs = (point.s > 0 ? 1 : -1, point.t > 0 ? 1 : -1)
        }
        let corner = (s: signs.s * center, t: signs.t * center)
        let s = 2 * point.s - corner.s, t = 2 * point.t - corner.t
        return signs.s == signs.t ? ((corner.s - t) / 2, (corner.t - s) / 2) : ((corner.s + t) / 2, (corner.t + s) / 2)
    }

    private static func turns(_ point: Point) -> Int {
        if point.s == 0 { return point.t == 0 ? 0 : point.t > 0 ? 3 : 1 }
        if point.s > 0 { return point.t >= 0 ? 2 : 1 }
        return point.t <= 0 ? 0 : 3
    }

    private static func turned(_ point: Point, _ turns: Int) -> Point {
        switch turns {
        case 1: return (point.t, -point.s)
        case 2: return (-point.s, -point.t)
        case 3: return (-point.t, point.s)
        default: return point
        }
    }
}

struct GLTFDracoSurface {
    let table: GLTFDracoCorners
    let sequence: GLTFDracoSequence

    @inline(__always)
    func entry(_ corner: Int) -> Int { Int(sequence.entries[table.vertex(corner)]) }
}

struct GLTFDracoPositions {
    let surface: GLTFDracoSurface
    let values: [Int32]

    @inline(__always)
    func at(_ corner: Int) -> (Int, Int, Int) {
        let start = surface.entry(corner) * 3
        return (Int(values[start]), Int(values[start + 1]), Int(values[start + 2]))
    }
}

struct GLTFDracoPredictor {
    let surface: GLTFDracoSurface
    let components: Int

    func parallelogram(_ values: inout [Int32], _ wrap: GLTFDracoWrap) {
        for (entry, corner) in surface.sequence.corners.enumerated() {
            let start = entry * components
            if let (far, next, previous) = parents(entry, Int(corner)) {
                for index in 0..<components {
                    values[start + index] = wrap.value(values[next + index] &+ values[previous + index] &- values[far + index], values[start + index])
                }
            } else {
                for index in start..<start + components { values[index] = wrap.value(entry > 0 ? values[index - components] : 0, values[index]) }
            }
        }
    }

    func constrained(_ values: inout [Int32], _ reader: inout GLTFDracoReader) throws {
        var creases: [(left: Int, flags: GLTFDracoFlags?)] = []
        for _ in 0..<4 {
            let count = try reader.count()
            creases.append((count, count > 0 ? try GLTFDracoFlags(&reader) : nil))
        }
        let wrap = try GLTFDracoWrap(&reader)
        var predicted = Array(repeating: Int32(0), count: components), found: [(far: Int, next: Int, previous: Int)] = []
        for entry in 0..<surface.sequence.corners.count {
            let start = Int(surface.sequence.corners[entry])
            var corner = start, turnsLeft = true
            found.removeAll(keepingCapacity: true)
            while corner >= 0, found.count < 4 {
                if let parents = parents(entry, corner) { found.append(parents) }
                corner = turnsLeft ? surface.table.left(corner) : surface.table.right(corner)
                if corner == start { break }
                if corner < 0, turnsLeft {
                    turnsLeft = false
                    corner = surface.table.right(start)
                }
            }
            var used: Int32 = 0
            for (far, next, previous) in found {
                let context = found.count - 1
                guard creases[context].left > 0, let isCrease = creases[context].flags?.next() else { throw GLTFDraco.damaged }
                creases[context].left -= 1
                guard !isCrease else { continue }
                used += 1
                for index in 0..<components { predicted[index] = predicted[index] &+ values[next + index] &+ values[previous + index] &- values[far + index] }
            }
            for index in 0..<components {
                let slot = entry * components + index
                let value = used > 1 ? predicted[index] / used : used == 1 ? predicted[index] : entry > 0 ? values[slot - components] : 0
                values[slot] = wrap.value(value, values[slot])
                predicted[index] = 0
            }
        }
    }

    func textureCoordinates(_ values: inout [Int32], _ reader: inout GLTFDracoReader, positions: GLTFDracoPositions) throws {
        let count = Int(try reader.number(4))
        guard components == 2, count <= surface.sequence.corners.count else { throw GLTFDraco.damaged }
        var flags = try GLTFDracoFlags(&reader)
        var orientations: [Bool] = [], last = true
        for _ in 0..<count {
            if !flags.next() { last.toggle() }
            orientations.append(last)
        }
        let wrap = try GLTFDracoWrap(&reader)
        for entry in 0..<surface.sequence.corners.count {
            let corner = Int(surface.sequence.corners[entry])
            let nextCorner = GLTFDracoCorners.next(corner), previousCorner = GLTFDracoCorners.previous(corner)
            let next = surface.entry(nextCorner), previous = surface.entry(previousCorner)
            var predicted: (Int32, Int32) = (0, 0)
            if next < entry, previous < entry {
                let n = (u: Int(values[next * 2]), v: Int(values[next * 2 + 1])), p = (u: Int(values[previous * 2]), v: Int(values[previous * 2 + 1]))
                if n != p, let turn = Self.projection(positions.at(corner), positions.at(nextCorner), positions.at(previousCorner)) {
                    guard let orientation = orientations.popLast() else { throw GLTFDraco.damaged }
                    let u = p.u - n.u, v = p.v - n.v, height = orientation ? turn.height : 0 &- turn.height
                    predicted.0 = Int32(truncatingIfNeeded: (n.u &* turn.length &+ u &* turn.along &+ v &* height) / turn.length)
                    predicted.1 = Int32(truncatingIfNeeded: (n.v &* turn.length &+ v &* turn.along &- u &* height) / turn.length)
                } else {
                    predicted = (Int32(n.u), Int32(n.v))
                }
            } else if next < entry {
                predicted = (values[next * 2], values[next * 2 + 1])
            } else if entry > 0 {
                predicted = (values[entry * 2 - 2], values[entry * 2 - 1])
            }
            values[entry * 2] = wrap.value(predicted.0, values[entry * 2])
            values[entry * 2 + 1] = wrap.value(predicted.1, values[entry * 2 + 1])
        }
    }

    func normals(_ values: inout [Int32], _ reader: inout GLTFDracoReader, positions: GLTFDracoPositions) throws {
        let octahedron = try GLTFDracoOctahedron(&reader)
        var flips = try GLTFDracoFlags(&reader)
        let areas = areas(positions)
        for entry in 0..<surface.sequence.corners.count {
            var normal = (areas[entry * 3], areas[entry * 3 + 1], areas[entry * 3 + 2])
            let sum = Int(truncatingIfNeeded: normal.0.magnitude &+ normal.1.magnitude &+ normal.2.magnitude)
            if sum > 1 << 29 {
                let part = sum >> 29
                normal = (normal.0 / part, normal.1 / part, normal.2 / part)
            }
            var (x, y, z) = canonical(normal, center: octahedron.center)
            if flips.next() { (x, y, z) = (-x, -y, -z) }
            let point = octahedron.value(octahedron.point(x, y, z), (Int(values[entry * 2]), Int(values[entry * 2 + 1])))
            values[entry * 2] = Int32(truncatingIfNeeded: point.s)
            values[entry * 2 + 1] = Int32(truncatingIfNeeded: point.t)
        }
    }

    @inline(__always)
    private func parents(_ entry: Int, _ corner: Int) -> (far: Int, next: Int, previous: Int)? {
        let opposite = surface.table.opposite(corner)
        guard opposite >= 0 else { return nil }
        let far = surface.entry(opposite), next = surface.entry(GLTFDracoCorners.next(opposite)), previous = surface.entry(GLTFDracoCorners.previous(opposite))
        return far < entry && next < entry && previous < entry ? (far * components, next * components, previous * components) : nil
    }

    private static func projection(_ tip: (Int, Int, Int), _ next: (Int, Int, Int), _ previous: (Int, Int, Int)) -> (length: Int, along: Int, height: Int)? {
        let edge = (previous.0 - next.0, previous.1 - next.1, previous.2 - next.2), side = (tip.0 - next.0, tip.1 - next.1, tip.2 - next.2)
        let length = dot(edge, edge)
        guard length > 0 else { return nil }
        let along = dot(side, edge)
        let foot = (side.0 &- edge.0 &* along / length, side.1 &- edge.1 &* along / length, side.2 &- edge.2 &* along / length)
        let area = UInt64(bitPattern: Int64(dot(foot, foot))) &* UInt64(length)
        return (length, along, Int(truncatingIfNeeded: root(area)))
    }

    private static func dot(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Int { a.0 &* b.0 &+ a.1 &* b.1 &+ a.2 &* b.2 }

    private static func root(_ value: UInt64) -> UInt64 {
        guard value > 0 else { return 0 }
        var root: UInt64 = 1 << UInt64((64 - value.leadingZeroBitCount) / 2)
        repeat { root = (root + value / root) / 2 } while root &* root > value
        return root
    }

    private func areas(_ positions: GLTFDracoPositions) -> [Int] {
        var areas = Array(repeating: 0, count: surface.sequence.corners.count * 3)
        for corner in stride(from: 0, to: surface.table.vertices.count, by: 3) {
            let a = positions.at(corner), b = positions.at(corner + 1), c = positions.at(corner + 2), area = Self.area(a, b, c)
            add(area, corner, b, c)
            add(area, corner + 1, c, a)
            add(area, corner + 2, a, b)
        }
        func add(_ whole: (Int, Int, Int), _ corner: Int, _ next: (Int, Int, Int), _ previous: (Int, Int, Int)) {
            let entry = surface.entry(corner), start = entry * 3
            let area = positions.surface.table.isSplit ? Self.area(positions.at(Int(surface.sequence.corners[entry])), next, previous) : whole
            areas[start] &+= area.0
            areas[start + 1] &+= area.1
            areas[start + 2] &+= area.2
        }
        return areas
    }

    private static func area(_ center: (Int, Int, Int), _ next: (Int, Int, Int), _ previous: (Int, Int, Int)) -> (Int, Int, Int) {
        let a = (next.0 - center.0, next.1 - center.1, next.2 - center.2), b = (previous.0 - center.0, previous.1 - center.1, previous.2 - center.2)
        return (a.1 &* b.2 &- a.2 &* b.1, a.2 &* b.0 &- a.0 &* b.2, a.0 &* b.1 &- a.1 &* b.0)
    }

    private func canonical(_ normal: (Int, Int, Int), center: Int) -> (Int, Int, Int) {
        let sum = Int(truncatingIfNeeded: normal.0.magnitude &+ normal.1.magnitude &+ normal.2.magnitude)
        guard sum > 0 else { return (center, 0, 0) }
        let x = Int(Int32(truncatingIfNeeded: normal.0 &* center / sum)), y = Int(Int32(truncatingIfNeeded: normal.1 &* center / sum))
        let z = center - abs(x) - abs(y)
        return (x, y, normal.2 >= 0 ? z : -z)
    }
}
