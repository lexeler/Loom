import Foundation

struct LoomDiscPlacement {
    static let cellLimit = 20_000
    static let obstacleLimit = 64
    static let workLimit = 2_000_000

    enum Term {
        case size
        case distance(Double, Double)
        case room(Double)
        case gap(spacing: Double, overlap: Double, cap: Double)
        case balance(Double, Double)
        case align(Double)
        case noise(Int)
    }

    struct Weighted {
        let term: Term
        let weight: Double
        let times: Double
    }

    let width: Double
    let height: Double
    let xs: [Double]
    let ys: [Double]
    let rects: [Double]
    let discs: [Double]

    static func call(_ spec: Value) -> Value {
        guard case let .record(r) = spec,
              let size = numbers(r["size"]), size.count == 2, size[0] > 0, size[1] > 0,
              let rectList = boxes(r["rects"], width: 4),
              let discList = boxes(r["discs"], width: 3),
              let (xs, ys) = candidates(r, width: size[0], height: size[1]) else { return .null }
        let placement = LoomDiscPlacement(width: size[0], height: size[1], xs: xs, ys: ys, rects: rectList, discs: discList)
        let terms = weighted(r["terms"]) ?? []
        guard xs.count * (rectList.count / 4 + discList.count / 3 * (2 + terms.count)) <= workLimit else { return .null }
        switch r["mode"]?.asString {
        case "nearest":
            guard let to = numbers(r["to"]), to.count == 2, let inset = r["inset"]?.asDouble, let clearance = r["clearance"]?.asDouble else { return .null }
            let reach = r["reach"]?.asDouble
            return placement.nearest(to[0], to[1], reach: reach, inset: inset, clearance: clearance).map { .list([.double($0.0), .double($0.1)]) } ?? .null
        case "best":
            guard let limit = r["limit"]?.asDouble, let minimum = r["min"]?.asDouble,
                  let room = numbers(r["room"]), room.count == 3,
                  let ease = numbers(r["ease"]), ease.count == 3,
                  !terms.isEmpty else { return .null }
            return placement.best(limit: limit, minimum: minimum, room: room, ease: ease, terms: terms).map { .list([.double($0.0), .double($0.1), .double($0.2)]) } ?? .null
        default:
            return .null
        }
    }

    static func candidates(_ r: LoomRecord, width: Double, height: Double) -> ([Double], [Double])? {
        if let points = r["points"], !points.isNull {
            guard case let .list(items) = points, items.count <= cellLimit else { return nil }
            var xs: [Double] = [], ys: [Double] = []
            for item in items {
                guard let p = numbers(item), p.count == 2 else { return nil }
                xs.append(p[0])
                ys.append(p[1])
            }
            return (xs, ys)
        }
        guard let step = r["step"]?.asDouble, step > 0, step.isFinite, let margin = r["margin"]?.asDouble, margin.isFinite, width.isFinite, height.isFinite else { return nil }
        let columns = ((width - 2 * margin) / step).rounded(.down) + 1
        let rows = ((height - 2 * margin) / step).rounded(.down) + 1
        guard columns >= 1, rows >= 1 else { return ([], []) }
        guard columns * rows <= Double(cellLimit), margin + step > margin, height - margin + step > height - margin, width - margin + step > width - margin else { return nil }
        var xs: [Double] = [], ys: [Double] = []
        var rowsLeft = Int(rows) + 1
        var y = margin
        while y <= height - margin {
            rowsLeft -= 1
            guard rowsLeft >= 0 else { return nil }
            var x = margin
            while x <= width - margin {
                guard xs.count < cellLimit else { return nil }
                xs.append(x)
                ys.append(y)
                x += step
            }
            y += step
        }
        return (xs, ys)
    }

    static func numbers(_ value: Value?) -> [Double]? {
        guard case let .list(items)? = value, items.count <= 8 else { return nil }
        var out: [Double] = []
        for item in items {
            guard let d = item.asDouble, d.isFinite else { return nil }
            out.append(d)
        }
        return out
    }

    static func boxes(_ value: Value?, width: Int) -> [Double]? {
        guard let value, !value.isNull else { return [] }
        guard case let .list(items) = value, items.count <= obstacleLimit else { return nil }
        var out: [Double] = []
        out.reserveCapacity(items.count * width)
        for item in items {
            guard let n = numbers(item), n.count == width else { return nil }
            out.append(contentsOf: n)
        }
        return out
    }

    static func weighted(_ value: Value?) -> [Weighted]? {
        guard case let .list(items)? = value, items.count <= 16 else { return nil }
        var out: [Weighted] = []
        for item in items {
            guard case let .record(t) = item, let kind = t["term"]?.asString, let weight = t["weight"]?.asDouble else { return nil }
            let times = t["times"]?.asDouble ?? 1
            let term: Term
            switch kind {
            case "size": term = .size
            case "distance":
                guard let to = numbers(t["to"]), to.count == 2 else { return nil }
                term = .distance(to[0], to[1])
            case "room":
                guard let cap = t["cap"]?.asDouble else { return nil }
                term = .room(cap)
            case "gap":
                guard let spacing = t["spacing"]?.asDouble, let overlap = t["overlap"]?.asDouble, let cap = t["cap"]?.asDouble else { return nil }
                term = .gap(spacing: spacing, overlap: overlap, cap: cap)
            case "balance":
                guard let to = numbers(t["to"]), to.count == 2 else { return nil }
                term = .balance(to[0], to[1])
            case "align":
                guard let width = t["width"]?.asDouble, width > 0 else { return nil }
                term = .align(width)
            case "noise":
                guard let seed = t["seed"]?.asInt else { return nil }
                term = .noise(seed)
            default: return nil
            }
            out.append(Weighted(term: term, weight: weight, times: times))
        }
        return out
    }

    static func noise(_ seed: Int) -> Double {
        var z = UInt64(bitPattern: Int64(seed)) &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }

    private static let slack = 1e-9
    private static let smallest = 1e-280

    @inline(__always)
    private static func isFarther(_ square: Double, than limit: Double) -> Bool {
        square > smallest && square > limit * limit * (1 + slack)
    }

    @inline(__always)
    private static func isNearer(_ dx: Double, _ dy: Double, than limit: Double) -> Bool {
        let square = dx * dx + dy * dy
        if !(limit > 0) || isFarther(square, than: limit) { return false }
        if square > smallest, square < limit * limit * (1 - slack) { return true }
        return hypot(dx, dy) < limit
    }

    private var edges: [SIMD4<Double>] {
        stride(from: 0, to: rects.count, by: 4).map { i in
            let x = rects[i], y = rects[i + 1]
            return SIMD4(x, y, x + rects[i + 2], y + rects[i + 3])
        }
    }

    private var circles: [SIMD4<Double>] {
        stride(from: 0, to: discs.count, by: 3).map { SIMD4(discs[$0], discs[$0 + 1], discs[$0 + 2], abs(discs[$0 + 2])) }
    }

    @inline(__always)
    private static func offset(_ x: Double, _ y: Double, to edge: SIMD4<Double>) -> (dx: Double, dy: Double) {
        (min(max(x, edge.x), edge.z) - x, min(max(y, edge.y), edge.w) - y)
    }

    private static func room(_ x: Double, _ y: Double, _ edges: [SIMD4<Double>]) -> Double {
        var room = Double.greatestFiniteMagnitude
        for edge in edges {
            let (dx, dy) = offset(x, y, to: edge)
            if !isFarther(dx * dx + dy * dy, than: room) { room = min(room, hypot(dx, dy)) }
        }
        return room
    }

    func nearest(_ tx: Double, _ ty: Double, reach: Double?, inset: Double, clearance: Double) -> (Double, Double)? {
        let innerWidth = width - 2 * inset, innerHeight = height - 2 * inset
        guard innerWidth >= 0, innerHeight >= 0 else { return nil }
        let maxX = inset + innerWidth, maxY = inset + innerHeight
        let edges = edges, circles = circles, count = xs.count
        var best: (Double, Double)?
        var distance = Double.greatestFiniteMagnitude
        candidates: for i in 0..<count {
            let x = xs[i], y = ys[i], dx = x - tx, dy = y - ty
            if Self.isFarther(dx * dx + dy * dy, than: distance) { continue }
            let d = hypot(dx, dy)
            guard d < distance, reach.map({ d <= $0 }) ?? true, x >= inset, x < maxX, y >= inset, y < maxY else { continue }
            for edge in edges {
                let (ex, ey) = Self.offset(x, y, to: edge)
                if Self.isNearer(ex, ey, than: clearance) { continue candidates }
            }
            for disc in circles where Self.isNearer(disc.x - x, disc.y - y, than: disc.z) { continue candidates }
            best = (x, y)
            distance = d
        }
        return best
    }

    func best(limit: Double, minimum: Double, room: [Double], ease: [Double], terms: [Weighted]) -> (Double, Double, Double)? {
        let edges = edges, circles = circles, count = xs.count
        let edgeUnit = room[0], rectUnit = room[1], discUnit = room[2]
        let ease = (base: ease[0], more: ease[1], range: ease[2])
        let largest = ease.base + ease.more
        let isBounded = minimum > 0 && ease.base >= 0 && ease.more >= 0 && ease.range > 0
        var gains = [Double](repeating: 0, count: terms.count)
        for i in terms.indices.dropLast().reversed() {
            gains[i] = gains[i + 1] + (isBounded ? Self.largestGain(terms[i + 1], size: limit * largest) : .infinity)
        }
        var best = -Double.greatestFiniteMagnitude
        var result: (Double, Double, Double)?
        candidates: for index in 0..<count {
            let x = xs[index], y = ys[index]
            let edgeRoom = min(min(x, width - x), min(y, height - y))
            var sc = min(limit, edgeRoom / edgeUnit)
            if isBounded, sc * largest < minimum { continue }
            let obstacleRoom = Self.room(x, y, edges)
            sc = min(sc, obstacleRoom / rectUnit)
            if isBounded, sc * largest < minimum { continue }
            for disc in circles {
                let dx = disc.x - x, dy = disc.y - y
                let reach = (sc + disc.z) * discUnit + (abs(sc) + disc.w) * discUnit * Self.slack
                if discUnit > 0, reach > 0, Self.isFarther(dx * dx + dy * dy, than: reach) { continue }
                sc = min(sc, hypot(dx, dy) / discUnit - disc.z)
                if isBounded, sc * largest < minimum { continue candidates }
            }
            let edgeGap = edgeRoom - edgeUnit * sc
            sc *= ease.base + ease.more * min(1, max(0, edgeGap / ease.range))
            guard sc >= minimum else { continue }
            var score = 0.0
            for i in 0..<terms.count {
                let t = terms[i], gain = gains[i]
                score += t.weight * Self.feature(t.term, x, y, sc, index, circles, edgeRoom: edgeRoom, obstacleRoom: obstacleRoom) * t.times
                if score + gain + (abs(score) + gain) * Self.slack < best { continue candidates }
            }
            if score > best {
                best = score
                result = (x, y, sc)
            }
        }
        return result
    }

    private static func largestGain(_ t: Weighted, size: Double) -> Double {
        let largest: Double
        switch t.term {
        case .distance, .balance, .align: return t.weight.sign == t.times.sign ? .infinity : 0
        case .noise: largest = 1
        case .size: largest = size
        case let .room(cap): largest = cap
        case let .gap(_, overlap, cap): largest = overlap >= 0 ? cap : .infinity
        }
        guard largest >= 0, t.weight.sign == t.times.sign else { return .infinity }
        return t.weight * largest * t.times
    }

    @inline(__always)
    private static func feature(_ term: Term, _ x: Double, _ y: Double, _ sc: Double, _ index: Int, _ circles: [SIMD4<Double>], edgeRoom: Double, obstacleRoom: Double) -> Double {
        switch term {
        case .size:
            return sc
        case let .distance(px, py):
            return hypot(x - px, y - py)
        case let .room(cap):
            return min(min(edgeRoom, obstacleRoom), cap)
        case let .gap(spacing, overlap, cap):
            var gap = cap > 0 ? cap : Double.greatestFiniteMagnitude
            for disc in circles {
                let dx = disc.x - x, dy = disc.y - y, around = spacing * (disc.z + sc)
                let reach = gap + around + (abs(gap) + abs(around)) * Self.slack
                if reach > 0, Self.isFarther(dx * dx + dy * dy, than: reach) { continue }
                gap = min(gap, hypot(dx, dy) - around)
            }
            return gap < 0 ? gap * overlap : min(gap, cap)
        case let .balance(bx, by):
            var sum = SIMD4(x * sc * sc, y * sc * sc, sc * sc, 0)
            for disc in circles { sum += SIMD4(disc.x, disc.y, 1, 0) * (disc.z * disc.z) }
            return hypot(sum.x / sum.z - bx, sum.y / sum.z - by)
        case let .align(w):
            var aligned = 0.0
            for disc in circles {
                let dx = abs(disc.x - x), dy = abs(disc.y - y)
                if dy < w { aligned += 1 - dy / w }
                if dx < w { aligned += 1 - dx / w }
            }
            return aligned
        case let .noise(seed):
            return noise(seed &+ index)
        }
    }
}
