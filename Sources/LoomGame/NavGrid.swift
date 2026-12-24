import Foundation

public struct LoomNavShape: Hashable {
    public enum Kind: UInt8 { case circle, box }

    public static let coordinateLimit: Float = 1e6
    public static let sizeLimit: Float = 1e5

    public let kind: Kind
    public let x: Float
    public let z: Float
    public let halfWidth: Float
    public let halfDepth: Float
    public let degrees: Float
    let cosine: Float
    let sine: Float
    let extentX: Float
    let extentZ: Float

    public init?(circleX x: Float, z: Float, radius: Float) {
        guard Self.valid(x, z), radius.isFinite, radius > 0, radius <= Self.sizeLimit else { return nil }
        kind = .circle
        self.x = x
        self.z = z
        halfWidth = radius
        halfDepth = radius
        degrees = 0
        cosine = 1
        sine = 0
        extentX = radius
        extentZ = radius
    }

    public init?(boxX x: Float, z: Float, width: Float, depth: Float, degrees turn: Float = 0) {
        guard Self.valid(x, z), width.isFinite, depth.isFinite, width > 0, depth > 0, width <= 2 * Self.sizeLimit, depth <= 2 * Self.sizeLimit,
              turn.isFinite, abs(turn) <= 1e6 else { return nil }
        var angle = turn.truncatingRemainder(dividingBy: 360)
        if angle < 0 { angle += 360 }
        kind = .box
        self.x = x
        self.z = z
        halfWidth = width * 0.5
        halfDepth = depth * 0.5
        degrees = angle
        switch angle {
        case 0: (cosine, sine) = (1, 0)
        case 90: (cosine, sine) = (0, 1)
        case 180: (cosine, sine) = (-1, 0)
        case 270: (cosine, sine) = (0, -1)
        default:
            let radians = Double(angle) * .pi / 180
            (cosine, sine) = (Float(cos(radians)), Float(sin(radians)))
        }
        extentX = abs(cosine) * halfWidth + abs(sine) * halfDepth
        extentZ = abs(sine) * halfWidth + abs(cosine) * halfDepth
    }

    static func valid(_ x: Float, _ z: Float) -> Bool {
        x.isFinite && z.isFinite && abs(x) <= coordinateLimit && abs(z) <= coordinateLimit
    }

    public static func == (a: LoomNavShape, b: LoomNavShape) -> Bool {
        a.kind == b.kind && a.x == b.x && a.z == b.z && a.halfWidth == b.halfWidth && a.halfDepth == b.halfDepth && a.degrees == b.degrees
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(x)
        hasher.combine(z)
        hasher.combine(halfWidth)
        hasher.combine(halfDepth)
        hasher.combine(degrees)
    }

    @inline(__always)
    public func distance(x px: Float, z pz: Float) -> Float {
        let dx = px - x, dz = pz - z
        if kind == .circle { return (dx * dx + dz * dz).squareRoot() - halfWidth }
        let lx = abs(dx * cosine - dz * sine) - halfWidth
        let lz = abs(dx * sine + dz * cosine) - halfDepth
        let ox = max(lx, 0), oz = max(lz, 0)
        return (ox * ox + oz * oz).squareRoot() + min(max(lx, lz), 0)
    }
}

public struct LoomNavPath: Equatable {
    public var points: [SIMD2<Float>]
    public var reached: Bool
}

struct LoomNavCellRect: Equatable {
    var i0: Int, j0: Int, i1: Int, j1: Int
    var isEmpty: Bool { i0 > i1 || j0 > j1 }
    var count: Int { isEmpty ? 0 : (i1 - i0 + 1) * (j1 - j0 + 1) }

    func intersection(_ other: LoomNavCellRect) -> LoomNavCellRect {
        LoomNavCellRect(i0: max(i0, other.i0), j0: max(j0, other.j0), i1: min(i1, other.i1), j1: min(j1, other.j1))
    }
}

private extension LoomNavShape {
    func write(to clearance: inout [Float], from corner: Int, columns: Int, _ xs: [Float], _ zs: [Float], _ area: LoomNavCellRect, within reach: Float, opening: Bool) {
        @inline(__always) func put(_ cell: Int, _ distance: Float) {
            if opening {
                if distance <= 0 && -distance > clearance[cell] { clearance[cell] = -distance }
            } else if distance < clearance[cell] {
                clearance[cell] = distance
            }
        }
        let dx = max(abs(xs[area.i0] - x), abs(xs[area.i1] - x)), dz = max(abs(zs[area.j0] - z), abs(zs[area.j1] - z))
        let margin = (dx + dz + halfWidth + halfDepth + reach) * 1e-5
        let width = halfWidth + reach + margin, depth = halfDepth + reach + margin
        var low = area.i0, high = area.i1
        @inline(__always) func keep(from first: Float, to last: Float) {
            (low, high) = (area.i0, area.i1)
            while low <= high, xs[low] - x < first { low += 1 }
            while low <= high, xs[high] - x > last { high -= 1 }
        }
        if kind == .circle {
            for j in area.j0...area.j1 {
                let row = corner + j * columns, dz = zs[j] - z, square = dz * dz
                let half = max(0, width * width - square).squareRoot()
                keep(from: -half, to: half)
                for i in stride(from: low, through: high, by: 1) {
                    let dx = xs[i] - x
                    put(row + i, (dx * dx + square).squareRoot() - halfWidth)
                }
            }
        } else if sine == 0 || cosine == 0 {
            let halfX = sine == 0 ? halfWidth : halfDepth, halfZ = sine == 0 ? halfDepth : halfWidth
            for j in area.j0...area.j1 {
                let row = corner + j * columns, lz = abs(zs[j] - z) - halfZ, oz = max(lz, 0), square = oz * oz
                for i in area.i0...area.i1 {
                    let lx = abs(xs[i] - x) - halfX, ox = max(lx, 0)
                    put(row + i, (ox * ox + square).squareRoot() + min(max(lx, lz), 0))
                }
            }
        } else {
            let culls = abs(sine) > 1e-3 && abs(cosine) > 1e-3
            for j in area.j0...area.j1 {
                let row = corner + j * columns, dz = zs[j] - z, across = dz * sine, along = dz * cosine
                if culls {
                    let a = (across - width) / cosine, b = (across + width) / cosine
                    let c = (-along - depth) / sine, d = (depth - along) / sine
                    keep(from: max(min(a, b), min(c, d)), to: min(max(a, b), max(c, d)))
                }
                for i in stride(from: low, through: high, by: 1) {
                    let dx = xs[i] - x
                    let lx = abs(dx * cosine - across) - halfWidth
                    let lz = abs(dx * sine + along) - halfDepth
                    let ox = max(lx, 0), oz = max(lz, 0)
                    put(row + i, (ox * ox + oz * oz).squareRoot() + min(max(lx, lz), 0))
                }
            }
        }
    }

    func interval(from a: SIMD2<Double>, delta: SIMD2<Double>, radius: Double, opening: Bool) -> Range<Double>? {
        let c = Double(cosine), s = Double(sine)
        let x = a.x - Double(self.x), z = a.y - Double(self.z)
        let px = x * c - z * s, pz = x * s + z * c
        let dx = delta.x * c - delta.y * s, dz = delta.x * s + delta.y * c
        let w = Double(halfWidth), h = Double(halfDepth)

        func disk(_ x: Double, _ z: Double, _ r: Double) -> Range<Double>? {
            let lengthSquared = dx * dx + dz * dz
            let cross = x * dz - z * dx
            let discriminant = r * r * lengthSquared - cross * cross
            guard discriminant > 0 else { return nil }
            let projection = -(x * dx + z * dz), span = discriminant.squareRoot()
            let low = max(0, (projection - span) / lengthSquared)
            let high = min(1, (projection + span) / lengthSquared)
            return low < high ? low..<high : nil
        }

        @inline(__always) func clip(_ part: Range<Double>, _ p: Double, _ d: Double, _ extent: Double) -> Range<Double>? {
            if d == 0 { return (opening ? abs(p) <= extent : abs(p) < extent) ? part : nil }
            let a = (-extent - p) / d, b = (extent - p) / d
            let low = max(part.lowerBound, min(a, b)), high = min(part.upperBound, max(a, b))
            return low < high ? low..<high : nil
        }

        func box(_ width: Double, _ depth: Double) -> Range<Double>? {
            clip(0..<1, px, dx, width).flatMap { clip($0, pz, dz, depth) }
        }

        if kind == .circle {
            let r = opening ? w - radius : w + radius
            return r > 0 ? disk(px, pz, r) : nil
        }
        if opening {
            guard w >= radius, h >= radius else { return nil }
            return box(w - radius, h - radius)
        }
        if radius == 0 { return box(w, h) }
        guard let bounds = box(w + radius, h + radius) else { return nil }
        @inline(__always) func join(_ a: Range<Double>?, _ b: Range<Double>?) -> Range<Double>? {
            guard let a, let b else { return a ?? b }
            return min(a.lowerBound, b.lowerBound)..<max(a.upperBound, b.upperBound)
        }
        let sides = join(box(w + radius, h), box(w, h + radius))
        if sides == bounds { return bounds }
        let near = join(disk(px - w, pz - h, radius), disk(px - w, pz + h, radius))
        let far = join(disk(px + w, pz - h, radius), disk(px + w, pz + h, radius))
        return join(sides, join(near, far))
    }
}

public final class LoomNavGrid {
    public static let bucketSpan = 8
    public static let radiusCells: Float = 4
    static let diagonalStep: Float = 1.4142135
    static let neighbours: [(Int, Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)]

    public let originX: Float
    public let originZ: Float
    public let sizeX: Float
    public let sizeZ: Float
    public let cell: Float
    public let columns: Int
    public let rows: Int
    public let maxRadius: Float
    public let shapeCellBudget: Int
    let cap: Float
    private let sampleWidthX: Float
    private let sampleWidthZ: Float
    private let exactInvCell: Float
    private let columnShift: Int
    private let columnMask: Int

    public private(set) var blocked: [LoomNavShape] = []
    public private(set) var open: [LoomNavShape] = []
    public private(set) var ignoredShapes = 0
    public private(set) var version = 0
    public private(set) var lastUpdatedCells = 0
    public private(set) var lastExpanded = 0
    public private(set) var work = 0

    public private(set) var clearance: [Float]
    private let bucketColumns: Int
    private let bucketRows: Int
    private var blockedFootprints: [Footprint] = []
    private var openFootprints: [Footprint] = []
    private var bucketFirst: [Int32]
    private var bucketBlockedEnd: [Int32]
    private var bucketItems: [Int32] = []
    private var shapeStamps: [UInt32] = []
    private var shapeGeneration: UInt32 = 0
    private var candidates: [Int32] = []

    private struct Footprint {
        var area: Int
        var buckets: LoomNavCellRect
    }

    private struct Visit {
        var cost: Float = 0
        var parent: Int32 = -1
        var opened: UInt32 = 0
        var closed: UInt32 = 0
    }

    private struct ComponentEntry {
        var radiusBits: UInt32; var radius: Float; var lastUse: Int
        var labels: [Int32]; var edges: [UInt8]; var passMask: [UInt64]; var safeMask: [UInt64]
        var sizes: [Int32]; var offsets: [Int]; var cells: [Int32]
    }
    private struct RadixQueue {
        struct Entry { var prio: UInt64 = 0; var node: Int32 = 0; var next: Int32 = -1 }
        var head = [Int32](repeating: -1, count: 65); var entries: [Entry] = []
        var zeroHeap: [(prio: UInt64, node: Int32)] = []
        var entryCount = 0; var mask: UInt64 = 0; var hasZero = false; var last: UInt64 = 0; var count = 0
        @inline(__always) mutating func reset() { for i in 0..<65 { head[i] = -1 }; zeroHeap.removeAll(keepingCapacity: true); entryCount = 0; mask = 0; hasZero = false; last = 0; count = 0 }
        mutating func reserve(_ n: Int) { if entries.count < n { entries = [Entry](repeating: Entry(), count: n) } }
        @inline(__always) mutating func zeroPush(prio: UInt64, node: Int32) {
            var i = zeroHeap.count
            zeroHeap.append((prio, node))
            while i > 0 {
                let p = (i &- 1) >> 1
                let parent = zeroHeap[p]
                if prio < parent.prio || (prio == parent.prio && node < parent.node) {
                    zeroHeap[i] = parent
                    i = p
                } else {
                    break
                }
            }
            zeroHeap[i] = (prio, node)
            hasZero = true
        }
        @inline(__always) mutating func zeroPop() -> (prio: UInt64, node: Int32) {
            let best = zeroHeap[0]
            let tail = zeroHeap.removeLast()
            let n = zeroHeap.count
            if n > 0 {
                var i = 0
                while true {
                    let l = (i &<< 1) &+ 1
                    if l >= n { break }
                    var c = l
                    var cv = zeroHeap[l]
                    let r = l &+ 1
                    if r < n {
                        let rv = zeroHeap[r]
                        if rv.prio < cv.prio || (rv.prio == cv.prio && rv.node < cv.node) {
                            c = r
                            cv = rv
                        }
                    }
                    if cv.prio < tail.prio || (cv.prio == tail.prio && cv.node < tail.node) {
                        zeroHeap[i] = cv
                        i = c
                    } else {
                        break
                    }
                }
                zeroHeap[i] = tail
            }
            hasZero = n > 0
            return best
        }
        @inline(__always) mutating func push(node nd: Int32, score: Float, cost: Float) {
            let p = UInt64(score.bitPattern) << 32 | UInt64(~cost.bitPattern)
            if p <= last { zeroPush(prio: p, node: nd); count &+= 1; return }
            let b = 64 &- (p ^ last).leadingZeroBitCount
            if entryCount == entries.count { entries.append(Entry()) }
            entries[entryCount] = Entry(prio: p, node: nd, next: head[b]); head[b] = Int32(entryCount); entryCount &+= 1
            mask |= 1 &<< (b &- 1); count &+= 1
        }
        @inline(__always) mutating func pop() -> (node: Int32, cost: Float) {
            count &-= 1
            if !hasZero {
                let b = mask.trailingZeroBitCount &+ 1, cur = head[b]; head[b] = -1; mask &= ~(1 &<< (b &- 1))
                var bestId = cur, bestE = entries[Int(cur)], it = bestE.next
                while it >= 0 { let e = entries[Int(it)]; if e.prio < bestE.prio || (e.prio == bestE.prio && e.node < bestE.node) { bestE = e; bestId = it }; it = e.next }
                last = bestE.prio; it = cur
                while it >= 0 {
                    let entry = entries[Int(it)]
                    let nxt = entry.next
                    if it != bestId {
                        let p = entry.prio
                        if p <= last { zeroPush(prio: p, node: entry.node) }
                        else {
                            let nb = 64 &- (p ^ last).leadingZeroBitCount
                            entries[Int(it)].next = head[nb]; head[nb] = it; mask |= 1 &<< (nb &- 1)
                        }
                    }
                    it = nxt
                }
                return (bestE.node, Float(bitPattern: ~UInt32(truncatingIfNeeded: bestE.prio)))
            }
            let best = zeroPop()
            return (best.node, Float(bitPattern: ~UInt32(truncatingIfNeeded: best.prio)))
        }
    }
    private var visits: [Visit] = []; private var searchGeneration: UInt32 = 0; private var heap = LoomPathHeap(); private var radixQueue = RadixQueue()
    private var componentCache: [ComponentEntry] = []; private var componentCacheVersion = -1; private var componentClock = 0; private var lastComponentSlot = -1
    private var lastPathVersion = -1; private var lastPathRadiusBits: UInt32 = 0; private var pathQueryScratch: [Int32] = []

    public var cellCount: Int { columns * rows }

    public init?(originX: Float, originZ: Float, sizeX: Float, sizeZ: Float, cell: Float, maxCells: Int = 1 << 20, shapeCellBudget: Int? = nil) {
        guard LoomNavShape.valid(originX, originZ), cell.isFinite, cell >= 0.01, cell <= 100,
              sizeX.isFinite, sizeZ.isFinite, sizeX > 0, sizeZ > 0, sizeX <= LoomNavShape.sizeLimit, sizeZ <= LoomNavShape.sizeLimit, maxCells > 0 else { return nil }
        let columns = max(1, Int((sizeX / cell - 0.5).rounded(.up)))
        let rows = max(1, Int((sizeZ / cell - 0.5).rounded(.up)))
        guard columns <= maxCells, rows <= maxCells, columns * rows <= maxCells else { return nil }
        self.originX = originX
        self.originZ = originZ
        self.sizeX = sizeX
        self.sizeZ = sizeZ
        self.cell = cell
        let halfCell = cell * 0.5
        sampleWidthX = sizeX < halfCell ? sizeX : cell
        sampleWidthZ = sizeZ < halfCell ? sizeZ : cell
        self.columns = columns; self.rows = rows
        if columns > 0 && (columns & (columns - 1)) == 0 { columnShift = columns.trailingZeroBitCount; columnMask = columns - 1 }
        else { columnShift = -1; columnMask = 0 }
        exactInvCell = cell.significand == 1.0 ? 1.0 / cell : 0
        maxRadius = cell * Self.radiusCells
        cap = maxRadius + cell
        self.shapeCellBudget = max(0, shapeCellBudget ?? min(maxCells, .max / 16) * 16)
        clearance = [Float](repeating: maxRadius + cell, count: columns * rows)
        bucketColumns = (columns + Self.bucketSpan - 1) / Self.bucketSpan
        bucketRows = (rows + Self.bucketSpan - 1) / Self.bucketSpan
        bucketFirst = [Int32](repeating: 0, count: bucketColumns * bucketRows + 1)
        bucketBlockedEnd = [Int32](repeating: 0, count: bucketColumns * bucketRows)
    }

    @inline(__always)
    func centerX(_ i: Int) -> Float { originX + (Float(i) + 0.5) * sampleWidthX }

    @inline(__always)
    func centerZ(_ j: Int) -> Float { originZ + (Float(j) + 0.5) * sampleWidthZ }

    @inline(__always)
    func center(_ c: Int) -> SIMD2<Float> {
        let j = c / columns
        return SIMD2(centerX(c - j * columns), centerZ(j))
    }

    @inline(__always) static func clampFloor(_ v: Float, max maxIdx: Int) -> Int {
        if !(v > 0) { return 0 }; return v >= Float(maxIdx) ? maxIdx : Int(v)
    }
    @inline(__always) static func clampCeil(_ v: Float, max maxIdx: Int) -> Int {
        if !(v > 0) { return 0 }; if v >= Float(maxIdx) { return maxIdx }
        let t = Int(v); return Float(t) < v ? t + 1 : t
    }
    @inline(__always) func column(_ x: Float) -> Int {
        Self.clampFloor(exactInvCell > 0 ? (x - originX) * exactInvCell : (x - originX) / cell, max: columns - 1)
    }
    @inline(__always) func row(_ z: Float) -> Int {
        Self.clampFloor(exactInvCell > 0 ? (z - originZ) * exactInvCell : (z - originZ) / cell, max: rows - 1)
    }

    func cellIndex(_ p: SIMD2<Float>) -> Int { row(p.y) * columns + column(p.x) }

    public func clamp(_ p: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(min(max(p.x, originX), originX + sizeX), min(max(p.y, originZ), originZ + sizeZ))
    }

    func cells(minX: Float, maxX: Float, minZ: Float, maxZ: Float) -> LoomNavCellRect {
        func bounds(_ low: Float, _ high: Float, _ origin: Float, _ sampleWidth: Float, _ count: Int) -> (Int, Int) {
            if sampleWidth < cell {
                let center = origin + 0.5 * sampleWidth
                return low <= center && center <= high ? (0, 0) : (1, -1)
            }
            let inv = exactInvCell
            let loV = (inv > 0 ? (low - origin) * inv : (low - origin) / cell) - 0.5
            let hiV = (inv > 0 ? (high - origin) * inv : (high - origin) / cell) - 0.5
            return (Self.clampCeil(loV, max: count), hiV >= 0 ? Self.clampFloor(hiV, max: count - 1) : -1)
        }
        let (i0, i1) = bounds(minX, maxX, originX, sampleWidthX, columns)
        let (j0, j1) = bounds(minZ, maxZ, originZ, sampleWidthZ, rows)
        return LoomNavCellRect(i0: i0, j0: j0, i1: i1, j1: j1)
    }

    func cells(_ s: LoomNavShape, pad: Float) -> LoomNavCellRect {
        cells(minX: s.x - s.extentX - pad, maxX: s.x + s.extentX + pad, minZ: s.z - s.extentZ - pad, maxZ: s.z + s.extentZ + pad)
    }

    public func clearance(at p: SIMD2<Float>) -> Float {
        evaluate(clamp(p))
    }

    @discardableResult
    public func update(blocked newBlocked: [LoomNavShape], open newOpen: [LoomNavShape]) -> Int {
        if version > 0, ignoredShapes == 0, newBlocked == blocked, newOpen == open {
            lastUpdatedCells = 0
            return 0
        }
        var budget = shapeCellBudget
        var ignored = 0
        var sameBuckets = version > 0
        func accept(_ shapes: [LoomNavShape], pad: Float, _ known: [LoomNavShape], _ footprints: [Footprint]) -> ([LoomNavShape], [Footprint]) {
            var out: [LoomNavShape] = [], prints: [Footprint] = []
            out.reserveCapacity(shapes.count)
            prints.reserveCapacity(shapes.count)
            for s in shapes {
                let slot = out.count
                let footprint = slot < known.count && known[slot] == s ? footprints[slot] : self.footprint(s, pad: pad)
                if footprint.area > budget {
                    ignored += 1
                    continue
                }
                budget -= footprint.area
                if sameBuckets, slot >= footprints.count || footprints[slot].buckets != footprint.buckets { sameBuckets = false }
                out.append(s)
                prints.append(footprint)
            }
            if out.count != known.count { sameBuckets = false }
            return (out, prints)
        }
        let (nextBlocked, nextBlockedFootprints) = accept(newBlocked, pad: cap, blocked, blockedFootprints)
        let (nextOpen, nextOpenFootprints) = accept(newOpen, pad: 0, open, openFootprints)
        ignoredShapes = ignored
        lastUpdatedCells = 0
        if version > 0 && nextBlocked == blocked && nextOpen == open { return 0 }
        var dirty: [LoomNavCellRect] = []
        var full = version == 0
        if !full {
            let changedBlocked = Self.changed(blocked, nextBlocked), changedOpen = Self.changed(open, nextOpen)
            if changedBlocked.count + changedOpen.count > 32 {
                full = true
            } else {
                dirty = (changedBlocked.map { cells($0, pad: cap) } + changedOpen.map { cells($0, pad: 0) }).filter { !$0.isEmpty }
                if dirty.reduce(0, { $0 + $1.count }) > cellCount / 2 {
                    full = true
                } else {
                    Self.mergeDirtyRects(&dirty)
                }
            }
        }
        blocked = nextBlocked
        open = nextOpen
        blockedFootprints = nextBlockedFootprints
        openFootprints = nextOpenFootprints
        if !sameBuckets { rebuildBuckets() }
        if full { dirty = [LoomNavCellRect(i0: 0, j0: 0, i1: columns - 1, j1: rows - 1)] }
        var updated = 0
        for rect in dirty {
            recompute(rect)
            updated += rect.count
        }
        version += 1
        lastUpdatedCells = updated
        return updated
    }

    private static func mergeDirtyRects(_ rects: inout [LoomNavCellRect]) {
        guard rects.count > 1 else { return }
        if rects.count > 2 {
            rects.sort { ($0.j0, $0.i0, $0.j1, $0.i1) < ($1.j0, $1.i0, $1.j1, $1.i1) }
        }
        var count = 0
        for read in rects.indices {
            var next = rects[read]
            var i = 0
            while i < count {
                let prior = rects[i]
                if next.i0 <= prior.i1 && prior.i0 <= next.i1 && next.j0 <= prior.j1 && prior.j0 <= next.j1 {
                    let joined = LoomNavCellRect(i0: min(next.i0, prior.i0), j0: min(next.j0, prior.j0),
                                                 i1: max(next.i1, prior.i1), j1: max(next.j1, prior.j1))
                    let overlap = next.intersection(prior)
                    if joined.count == next.count + prior.count - overlap.count {
                        next = joined
                        count -= 1
                        rects[i] = rects[count]
                        i = 0
                        continue
                    }
                }
                i += 1
            }
            rects[count] = next
            count += 1
        }
        rects.removeLast(rects.count - count)
    }

    static func changed(_ old: [LoomNavShape], _ new: [LoomNavShape]) -> [LoomNavShape] {
        var counts: [LoomNavShape: Int] = [:]
        let common = min(old.count, new.count)
        for i in 0..<common where old[i] != new[i] {
            counts[old[i], default: 0] += 1
            counts[new[i], default: 0] -= 1
        }
        for s in old.dropFirst(common) { counts[s, default: 0] += 1 }
        for s in new.dropFirst(common) { counts[s, default: 0] -= 1 }
        return counts.compactMap { $0.value == 0 ? nil : $0.key }
    }

    private func footprint(_ s: LoomNavShape, pad: Float) -> Footprint {
        let area = cells(s, pad: pad).count, r = cells(s, pad: pad + cell), span = Self.bucketSpan
        return Footprint(area: area, buckets: r.isEmpty ? r : LoomNavCellRect(i0: r.i0 / span, j0: r.j0 / span, i1: r.i1 / span, j1: r.j1 / span))
    }

    private func rebuildBuckets() {
        let bucketCount = bucketColumns * bucketRows, bucketColumns = self.bucketColumns
        let ranges = (blockedFootprints + openFootprints).map(\.buckets)
        let total = ranges.count
        var first = [Int32](repeating: 0, count: bucketCount + 1)
        for range in ranges where !range.isEmpty {
            for bj in range.j0...range.j1 {
                let base = bj * bucketColumns + 1
                for bi in range.i0...range.i1 { first[base + bi] += 1 }
            }
        }
        for b in 0..<bucketCount { first[b + 1] += first[b] }
        var cursor = first
        var items = [Int32](repeating: 0, count: Int(first[bucketCount]))
        func fill(_ shapes: Range<Int>) {
            for k in shapes where !ranges[k].isEmpty {
                let range = ranges[k]
                for bj in range.j0...range.j1 {
                    let base = bj * bucketColumns
                    for bi in range.i0...range.i1 {
                        let next = cursor[base + bi]
                        items[Int(next)] = Int32(k)
                        cursor[base + bi] = next + 1
                    }
                }
            }
        }
        fill(0..<blockedFootprints.count)
        let blockedEnd = cursor
        fill(blockedFootprints.count..<total)
        bucketFirst = first
        bucketBlockedEnd = blockedEnd
        bucketItems = items
        if shapeStamps.count < total {
            shapeStamps = [UInt32](repeating: 0, count: total)
            shapeGeneration = 0
        }
    }

    private func beginCandidates() {
        if shapeGeneration == UInt32.max {
            for i in shapeStamps.indices { shapeStamps[i] = 0 }
            shapeGeneration = 0
        }
        shapeGeneration += 1
        candidates.removeAll(keepingCapacity: true)
    }

    private func collectCandidates(in rect: LoomNavCellRect) {
        let span = Self.bucketSpan
        for bj in (rect.j0 / span)...(rect.j1 / span) {
            for bi in (rect.i0 / span)...(rect.i1 / span) {
                let b = bj * bucketColumns + bi
                for k in Int(bucketFirst[b])..<Int(bucketFirst[b + 1]) {
                    let item = bucketItems[k]
                    if shapeStamps[Int(item)] != shapeGeneration {
                        shapeStamps[Int(item)] = shapeGeneration
                        candidates.append(item)
                    }
                }
            }
        }
    }

    private func recompute(_ rect: LoomNavCellRect) {
        beginCandidates()
        collectCandidates(in: rect)
        candidates.sort()
        let blocked = self.blocked, open = self.open, columns = self.columns, cap = self.cap
        let xs = (rect.i0...rect.i1).map(centerX), zs = (rect.j0...rect.j1).map(centerZ)
        var clearance: [Float] = []
        swap(&clearance, &self.clearance)
        defer { swap(&clearance, &self.clearance) }
        if version > 0 {
            for j in rect.j0...rect.j1 {
                let base = j * columns
                for i in rect.i0...rect.i1 { clearance[base + i] = cap }
            }
        }
        for item in candidates {
            let k = Int(item)
            let opening = k >= blocked.count
            let shape = opening ? open[k - blocked.count] : blocked[k]
            let area = cells(shape, pad: opening ? 0 : cap).intersection(rect)
            guard !area.isEmpty else { continue }
            work += area.count
            let corner = rect.j0 * columns + rect.i0
            let part = LoomNavCellRect(i0: area.i0 - rect.i0, j0: area.j0 - rect.j0, i1: area.i1 - rect.i0, j1: area.j1 - rect.j0)
            shape.write(to: &clearance, from: corner, columns: columns, xs, zs, part, within: opening ? 0 : cap, opening: opening)
        }
    }

    @inline(__always) private func bucket(_ i: Int, _ j: Int) -> Int { (j >> 3) * bucketColumns + (i >> 3) }
    func evaluate(_ p: SIMD2<Float>) -> Float {
        work += 1
        let px = p.x, pz = p.y, b = bucket(column(px), row(pz))
        let start = Int(bucketFirst[b]), blockedEnd = Int(bucketBlockedEnd[b]), end = Int(bucketFirst[b + 1])
        var value = cap; if start == end { return value }
        for k in start..<blockedEnd {
            let s = blocked[Int(bucketItems[k])], dx = px - s.x, dz = pz - s.z, gap = value > 0 ? value : 0
            if s.kind == .circle {
                if abs(dx) > s.extentX + gap + 1e-4 || abs(dz) > s.extentZ + gap + 1e-4 || value + s.halfWidth < 0 { continue }
                let d2 = dx * dx + dz * dz, lim = (value + s.halfWidth) * 1.0002 + 1e-4; if d2 > lim * lim { continue }
                let d = d2.squareRoot() - s.halfWidth; if d < value { value = d }
            } else {
                let bg = gap * 1.415 + 1e-4; if abs(dx) > s.extentX + bg || abs(dz) > s.extentZ + bg { continue }
                let lx = abs(dx * s.cosine - dz * s.sine) - s.halfWidth; if lx > value { continue }
                let lz = abs(dx * s.sine + dz * s.cosine) - s.halfDepth; if lz > value { continue }
                let d = (lx <= 0 && lz <= 0) ? max(lx, lz) : (max(lx, 0) * max(lx, 0) + max(lz, 0) * max(lz, 0)).squareRoot()
                if d < value { value = d }
            }
        }
        if blockedEnd < end {
            let bc = blocked.count
            for k in blockedEnd..<end {
                let s = open[Int(bucketItems[k]) - bc], dx = px - s.x, dz = pz - s.z
                if abs(dx) > s.extentX || abs(dz) > s.extentZ { continue }
                let depth = -s.distance(x: px, z: pz)
                if depth >= 0 && depth > value { value = depth }
            }
        }
        return value
    }

    func segmentClear(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ r: Float, _ fa: Float, _ fb: Float, limit: Int = .max) -> Bool {
        if fa < r || fb < r { return false }
        if a == b || blocked.isEmpty { return true }
        let forward = a.x != b.x ? a.x < b.x : a.y < b.y
        let (first, last) = forward ? (a, b) : (b, a)
        let start = SIMD2<Double>(first), delta = SIMD2<Double>(last) - start
        let margin = Double(min(fa, fb)) - Double(r)
        if 4 * margin * margin >= (delta * delta).sum() { return true }
        let span = Double(cell) * Double(Self.bucketSpan)
        let count = max(1, Int((max(abs(delta.x), abs(delta.y)) / span).rounded(.up)))
        guard count <= limit - work else { return false }
        work += count
        let blocked = self.blocked, open = self.open
        let middle = start + delta * 0.5, reach = SIMD2(abs(delta.x), abs(delta.y)) * 0.5 + Double(r)
        var obstacles: [Range<Double>] = [], openings: [Range<Double>] = []
        func crosses(_ item: Int32) -> Bool {
            let k = Int(item)
            let opening = k >= blocked.count
            let shape = opening ? open[k - blocked.count] : blocked[k]
            let gap = SIMD2(abs(Double(shape.x) - middle.x), abs(Double(shape.z) - middle.y)) - reach
            if gap.x > Double(shape.extentX) * 1.001 || gap.y > Double(shape.extentZ) * 1.001 { return true }
            guard let interval = shape.interval(from: start, delta: delta, radius: Double(r), opening: opening) else { return true }
            if opening {
                openings.append(interval)
            } else {
                if open.isEmpty { return false }
                obstacles.append(interval)
            }
            return true
        }
        var i = column(first.x), j = row(first.y)
        let b = bucket(i, j)
        if count == 1, b == bucket(column(last.x), row(last.y)) {
            for k in bucketFirst[b]..<bucketFirst[b + 1] where !crosses(bucketItems[Int(k)]) { return false }
        } else if open.isEmpty {
            beginCandidates()
            for step in 1...count {
                let p = step == count ? last : SIMD2<Float>(start + delta * (Double(step) / Double(count)))
                let ni = column(p.x), nj = row(p.y)
                for bj in (min(j, nj) >> 3)...(max(j, nj) >> 3) {
                    let rb = bj * bucketColumns
                    for bi in (min(i, ni) >> 3)...(max(i, ni) >> 3) {
                        for k in Int(bucketFirst[rb + bi])..<Int(bucketFirst[rb + bi + 1]) {
                            let item = bucketItems[k]
                            if shapeStamps[Int(item)] != shapeGeneration { shapeStamps[Int(item)] = shapeGeneration; if !crosses(item) { return false } }
                        }
                    }
                }
                i = ni; j = nj
            }
            return true
        } else {
            beginCandidates()
            for step in 1...count {
                let p = step == count ? last : SIMD2<Float>(start + delta * (Double(step) / Double(count)))
                let ni = column(p.x), nj = row(p.y)
                collectCandidates(in: LoomNavCellRect(i0: min(i, ni), j0: min(j, nj), i1: max(i, ni), j1: max(j, nj)))
                i = ni
                j = nj
            }
            for item in candidates where !crosses(item) { return false }
        }
        if obstacles.isEmpty { return true }
        obstacles.sort { $0.lowerBound < $1.lowerBound }
        openings.sort { $0.lowerBound < $1.lowerBound }
        var covered = 0.0, next = 0
        for interval in obstacles {
            covered = max(covered, interval.lowerBound)
            while covered < interval.upperBound {
                guard next < openings.count, openings[next].lowerBound <= covered else { return false }
                covered = max(covered, openings[next].upperBound)
                next += 1
            }
        }
        return true
    }

    @inline(__always)
    func edgeClear(_ c: Int, _ n: Int, _ r: Float) -> Bool {
        segmentClear(center(c), center(n), r, clearance[c], clearance[n])
    }

    func radius(_ r: Float) -> Float {
        r.isFinite ? min(max(r, 0), maxRadius) : 0
    }

    func nearestWalkable(_ p: SIMD2<Float>, _ r: Float, ci: Int? = nil, cj: Int? = nil) -> Int? {
        let ci = ci ?? column(p.x), cj = cj ?? row(p.y), cols = columns, rows = self.rows
        if clearance[cj * cols + ci] >= r { return cj * cols + ci }
        let ox = originX, oz = originZ, swx = sampleWidthX, swz = sampleWidthZ, px = p.x, py = p.y, cell = self.cell
        var best = -1, bestDistance = Float.infinity, checks = 0
        var grid: [Float] = []; swap(&grid, &clearance); defer { swap(&grid, &clearance); work += checks }
        let rings = max(ci, cols - 1 - ci, cj, rows - 1 - cj); var ring = 1
        while ring <= rings {
            if best >= 0, (Float(ring) - 0.5) * cell > bestDistance.squareRoot() { break }
            let j0 = cj - ring, j1 = cj + ring, i0 = ci - ring, i1 = ci + ring, loI = max(i0, 0), hiI = min(i1, cols - 1)
            if j0 >= 0 {
                let base = j0 * cols, qz = (oz + (Float(j0) + 0.5) * swz) - py, qz2 = qz * qz
                for i in loI...hiI { checks += 1; let c = base + i; if grid[c] >= r { let qx = (ox + (Float(i) + 0.5) * swx) - px, d = qx * qx + qz2; if d < bestDistance || (d == bestDistance && c < best) { best = c; bestDistance = d } } }
            }
            if i0 >= 0 || i1 < cols {
                let qx0 = i0 >= 0 ? (ox + (Float(i0) + 0.5) * swx) - px : 0, qx1 = i1 < cols ? (ox + (Float(i1) + 0.5) * swx) - px : 0
                for j in max(0, j0 + 1)..<min(rows, j1) {
                    let base = j * cols, qz = (oz + (Float(j) + 0.5) * swz) - py, qz2 = qz * qz
                    if i0 >= 0 { checks += 1; let c = base + i0; if grid[c] >= r { let d = qx0 * qx0 + qz2; if d < bestDistance || (d == bestDistance && c < best) { best = c; bestDistance = d } } }
                    if i1 < cols { checks += 1; let c = base + i1; if grid[c] >= r { let d = qx1 * qx1 + qz2; if d < bestDistance || (d == bestDistance && c < best) { best = c; bestDistance = d } } }
                }
            }
            if j1 < rows {
                let base = j1 * cols, qz = (oz + (Float(j1) + 0.5) * swz) - py, qz2 = qz * qz
                for i in loI...hiI { checks += 1; let c = base + i; if grid[c] >= r { let qx = (ox + (Float(i) + 0.5) * swx) - px, d = qx * qx + qz2; if d < bestDistance || (d == bestDistance && c < best) { best = c; bestDistance = d } } }
            }
            ring += 1
        }
        return best >= 0 ? best : nil
    }

    private func startCell(_ p: SIMD2<Float>, _ r: Float, _ fp: Float) -> Int? {
        if fp < r { return nearestWalkable(p, r) }
        let ci = column(p.x), cj = row(p.y)
        let j0 = max(cj - 1, 0), j1 = min(cj + 1, rows - 1), i0 = max(ci - 1, 0), i1 = min(ci + 1, columns - 1)
        var pickedMask = 0
        while true {
            var bestC = -1, bestBit = 0, bit = 1, bestD = Float.infinity
            for j in j0...j1 {
                let base = j * columns, z = centerZ(j)
                for i in i0...i1 {
                    if pickedMask & bit == 0 {
                        let c = base + i
                        if clearance[c] >= r { let qx = centerX(i) - p.x, qz = z - p.y, d = qx * qx + qz * qz; if d < bestD || (d == bestD && c < bestC) { bestD = d; bestC = c; bestBit = bit } }
                    }
                    bit <<= 1
                }
            }
            if bestC < 0 { return nil }; pickedMask |= bestBit
            let fc = clearance[bestC], m = Double(min(fp, fc)) - Double(r)
            let cBest = center(bestC), bdx = Double(cBest.x) - Double(p.x), bdz = Double(cBest.y) - Double(p.y)
            if 4 * m * m >= bdx * bdx + bdz * bdz || segmentClear(p, cBest, r, fp, fc) { return bestC }
        }
    }
    private func hasMatchingVisibleExit(_ p: SIMD2<Float>, _ r: Float, _ fp: Float, slot: Int, targetLabel: Int32) -> Bool {
        let ci = column(p.x), cj = row(p.y)
        for j in max(cj - 1, 0)...min(cj + 1, rows - 1) {
            let base = j * columns, z = centerZ(j)
            for i in max(ci - 1, 0)...min(ci + 1, columns - 1) {
                let c = base + i
                if componentCache[slot].labels[c] == targetLabel {
                    let fc = clearance[c], qx = Double(centerX(i)) - Double(p.x), qz = Double(z) - Double(p.y), m = Double(min(fp, fc)) - Double(r)
                    if 4 * m * m >= qx * qx + qz * qz || segmentClear(p, SIMD2(centerX(i), z), r, fp, fc) { return true }
                }
            }
        }
        return false
    }

    private func visibleCells(_ p: SIMD2<Float>, _ r: Float, _ fp: Float, including: (Int) -> Bool = { _ in true }) -> [Int] {
        guard fp >= r else { return [] }
        let ci = column(p.x), cj = row(p.y)
        var found: [(Float, Int)] = []
        for j in max(cj - 1, 0)...min(cj + 1, rows - 1) {
            for i in max(ci - 1, 0)...min(ci + 1, columns - 1) {
                let c = j * columns + i
                guard clearance[c] >= r && including(c) else { continue }
                let q = center(c) - p
                found.append((q.x * q.x + q.y * q.y, c))
            }
        }
        found.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        return found.compactMap { segmentClear(p, center($0.1), r, fp, clearance[$0.1]) ? $0.1 : nil }
    }

    private func nextSearchGeneration() -> UInt32 {
        if visits.count != cellCount || searchGeneration == .max {
            visits = [Visit](repeating: Visit(), count: cellCount)
            searchGeneration = 0
        }
        searchGeneration += 1
        return searchGeneration
    }

    private struct Steps {
        let straight: Float
        let diagonal: Float

        init(_ grid: LoomNavGrid, radius: Float) {
            let far = max(abs(grid.originX), abs(grid.originZ), abs(grid.originX + grid.sizeX), abs(grid.originZ + grid.sizeZ))
            straight = radius + grid.cell * 0.501 + far.ulp * 2
            diagonal = radius + grid.cell * LoomNavGrid.diagonalStep * 0.501 + far.ulp * 2
        }

        @inline(__always)
        func areOpen(_ from: Float, _ to: Float, direction: Int) -> Bool {
            min(from, to) >= (direction < 4 ? straight : diagonal)
        }
    }

    @inline(__always) private static func octileH(_ ni: Int, _ nj: Int, _ ai: Int, _ aj: Int, _ cell: Float, _ de: Float, _ slack: Float) -> Float {
        let dx = abs(ni &- ai), dz = abs(nj &- aj)
        return max(0, cell * (Float(max(dx, dz)) + de * Float(min(dx, dz))) - slack)
    }
    private func searchWithEdges(from start: Int, goals: [Int], singleGoal: Int, trackBest: Bool, aim: Int, slack: Float, target: SIMD2<Float>, slot: Int, maxExpanded: Int) -> (end: Int, reached: Bool) {
        ensureEdges(slot, componentCache[slot].radius)
        let stamp = nextSearchGeneration()
        var visits: [Visit] = [], rq = RadixQueue(), edges: [UInt8] = []
        swap(&visits, &self.visits); swap(&rq, &self.radixQueue); swap(&edges, &componentCache[slot].edges)
        defer { swap(&visits, &self.visits); swap(&rq, &self.radixQueue); swap(&edges, &componentCache[slot].edges) }
        rq.reset(); rq.reserve(min(cellCount * 2, 1 << 16))
        let cols = columns, colShift = columnShift, colMask = columnMask
        let ai = colShift >= 0 ? aim & colMask : aim % cols, aj = colShift >= 0 ? aim >> colShift : aim / cols
        let si = colShift >= 0 ? start & colMask : start % cols, sj = colShift >= 0 ? start >> colShift : start / cols
        let cell = self.cell, de = Self.diagonalStep - 1, diagonal = cell * Self.diagonalStep
        let ox = originX, oz = originZ, swx = sampleWidthX, swz = sampleWidthZ, tx = target.x, tz = target.y
        visits[start] = Visit(cost: 0, parent: -1, opened: stamp, closed: 0)
        rq.push(node: Int32(start), score: Self.octileH(si, sj, ai, aj, cell, de, slack), cost: 0)
        var best = start, expanded = 0, reached = false, bestDistance = Float.infinity, bestCost = Float.infinity
        while rq.count > 0 {
            let top = rq.pop(), c = Int(top.node), kc = visits[c]
            if kc.closed == stamp || top.cost > kc.cost { continue }
            if expanded >= maxExpanded { break }
            visits[c].closed = stamp; expanded &+= 1
            let j = colShift >= 0 ? c >> colShift : c / cols, i = colShift >= 0 ? c & colMask : c - j * cols
            if trackBest {
                let qx = (ox + (Float(i) + 0.5) * swx) - tx, qz = (oz + (Float(j) + 0.5) * swz) - tz, d = qx * qx + qz * qz
                if d < bestDistance || (d == bestDistance && (top.cost < bestCost || (top.cost == bestCost && c < best))) { best = c; bestDistance = d; bestCost = top.cost }
            }
            if singleGoal >= 0 { if c == singleGoal { best = c; reached = true; break } }
            else if goals.contains(c) { best = c; reached = true; break }
            let mask = edges[c], sc = top.cost + cell, dc = top.cost + diagonal
            if mask & 1 != 0 { let n = c &+ 1, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || sc < kn.cost) { visits[n] = Visit(cost: sc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: sc + Self.octileH(i &+ 1, j, ai, aj, cell, de, slack), cost: sc) } }
            if mask & 2 != 0 { let n = c &- 1, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || sc < kn.cost) { visits[n] = Visit(cost: sc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: sc + Self.octileH(i &- 1, j, ai, aj, cell, de, slack), cost: sc) } }
            if mask & 4 != 0 { let n = c &+ cols, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || sc < kn.cost) { visits[n] = Visit(cost: sc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: sc + Self.octileH(i, j &+ 1, ai, aj, cell, de, slack), cost: sc) } }
            if mask & 8 != 0 { let n = c &- cols, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || sc < kn.cost) { visits[n] = Visit(cost: sc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: sc + Self.octileH(i, j &- 1, ai, aj, cell, de, slack), cost: sc) } }
            if mask & 16 != 0 { let n = c &+ cols &+ 1, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || dc < kn.cost) { visits[n] = Visit(cost: dc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: dc + Self.octileH(i &+ 1, j &+ 1, ai, aj, cell, de, slack), cost: dc) } }
            if mask & 32 != 0 { let n = c &+ cols &- 1, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || dc < kn.cost) { visits[n] = Visit(cost: dc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: dc + Self.octileH(i &- 1, j &+ 1, ai, aj, cell, de, slack), cost: dc) } }
            if mask & 64 != 0 { let n = c &- cols &+ 1, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || dc < kn.cost) { visits[n] = Visit(cost: dc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: dc + Self.octileH(i &+ 1, j &- 1, ai, aj, cell, de, slack), cost: dc) } }
            if mask & 128 != 0 { let n = c &- cols &- 1, kn = visits[n]; if kn.closed != stamp && (kn.opened != stamp || dc < kn.cost) { visits[n] = Visit(cost: dc, parent: top.node, opened: stamp, closed: kn.closed); rq.push(node: Int32(n), score: dc + Self.octileH(i &- 1, j &- 1, ai, aj, cell, de, slack), cost: dc) } }
        }
        work += expanded; lastExpanded = expanded
        return (best, reached)
    }
    private func closestCells(in slot: Int, label: Int32, target: SIMD2<Float>, out: inout [Int32]) {
        out.removeAll(keepingCapacity: true)
        let cols = columns, colShift = columnShift, colMask = columnMask
        let ox = originX, oz = originZ, swx = sampleWidthX, swz = sampleWidthZ, tx = target.x, tz = target.y
        let li = Int(label), lo = componentCache[slot].offsets[li], hi = componentCache[slot].offsets[li + 1]
        var cells: [Int32] = []; swap(&cells, &componentCache[slot].cells); defer { swap(&cells, &componentCache[slot].cells) }
        var bestDistance = Float.infinity
        for idx in lo..<hi {
            let cellId = cells[idx], c = Int(cellId)
            let j = colShift >= 0 ? c >> colShift : c / cols, i = colShift >= 0 ? c & colMask : c - j * cols
            let qx = (ox + (Float(i) + 0.5) * swx) - tx, qz = (oz + (Float(j) + 0.5) * swz) - tz, d = qx * qx + qz * qz
            if d < bestDistance { bestDistance = d; out.removeAll(keepingCapacity: true); out.append(cellId) }
            else if d == bestDistance { out.append(cellId) }
        }
    }
    private func search(from start: Int, goals: [Int], aim: Int, slack: Float, target: SIMD2<Float>, radius r: Float, maxExpanded: Int, otherStarts: [Int] = []) -> (end: Int, reached: Bool) {
        let stamp = nextSearchGeneration()
        var visits: [Visit] = [], heap = LoomPathHeap()
        swap(&visits, &self.visits)
        swap(&heap, &self.heap)
        defer {
            swap(&visits, &self.visits)
            swap(&heap, &self.heap)
        }
        heap.removeAll()
        let ai = aim % columns, aj = aim / columns
        let cell = self.cell, columns = self.columns, rows = self.rows, clearance = self.clearance
        let steps = Steps(self, radius: r)
        let diagonal = cell * Self.diagonalStep
        func heuristic(_ i: Int, _ j: Int) -> Float {
            let dx = abs(i - ai), dz = abs(j - aj)
            return max(0, cell * (Float(max(dx, dz)) + (Self.diagonalStep - 1) * Float(min(dx, dz))) - slack)
        }
        visits[start].cost = 0
        visits[start].parent = -1
        visits[start].opened = stamp
        heap.push(node: Int32(start), score: heuristic(start % columns, start / columns), cost: 0)
        for c in otherStarts {
            visits[c] = Visit(cost: 0, parent: -1, opened: stamp, closed: 0)
            heap.push(node: Int32(c), score: heuristic(c % columns, c / columns), cost: 0)
        }
        var best = start
        var bestDistance = Float.infinity
        var bestCost = Float.infinity
        var expanded = 0
        var reached = false
        let neighbours = Self.neighbours
        while !heap.isEmpty {
            let top = heap.pop()
            let c = Int(top.node)
            if visits[c].closed == stamp || top.cost > visits[c].cost { continue }
            if expanded >= maxExpanded { break }
            visits[c].closed = stamp
            expanded += 1
            let j = c / columns, i = c - j * columns
            let q = SIMD2(centerX(i), centerZ(j)) - target
            let d = q.x * q.x + q.y * q.y
            if d < bestDistance || (d == bestDistance && (top.cost < bestCost || (top.cost == bestCost && c < best))) {
                best = c
                bestDistance = d
                bestCost = top.cost
            }
            if goals.contains(c) {
                best = c
                reached = true
                break
            }
            let room = clearance[c]
            for direction in 0..<8 {
                let ni = i + neighbours[direction].0, nj = j + neighbours[direction].1
                guard ni >= 0, ni < columns, nj >= 0, nj < rows else { continue }
                let n = nj * columns + ni
                guard clearance[n] >= r else { continue }
                let known = visits[n]
                if known.closed == stamp { continue }
                let cost = top.cost + (direction < 4 ? cell : diagonal)
                if known.opened == stamp && cost >= known.cost { continue }
                guard steps.areOpen(room, clearance[n], direction: direction) || edgeClear(c, n, r) else { continue }
                visits[n] = Visit(cost: cost, parent: Int32(c), opened: stamp, closed: known.closed)
                heap.push(node: Int32(n), score: cost + heuristic(ni, nj), cost: cost)
            }
        }
        work += expanded
        lastExpanded = expanded
        return (best, reached)
    }

    public func path(from: SIMD2<Float>, to: SIMD2<Float>, radius: Float, maxExpanded: Int = 20_000, smoothingWork: Int = 50_000) -> LoomNavPath? {
        guard from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { return nil }
        lastExpanded = 0
        let r = self.radius(radius), a = clamp(from), b = clamp(to)
        if blocked.isEmpty { work += 2; return LoomNavPath(points: a == b ? [a] : [a, b], reached: b == to) }
        let fa = evaluate(a), fb = evaluate(b)
        if segmentClear(a, b, r, fa, fb) { return LoomNavPath(points: a == b ? [a] : [a, b], reached: b == to) }
        guard let start = startCell(a, r, fa) else { return nil }
        let exits = visibleCells(b, r, fb), goals: [Int], aim: Int, slack: Float
        if exits.isEmpty { guard let near = nearestWalkable(b, r) else { return nil }; goals = [near]; aim = near; slack = 0 }
        else { goals = exits; aim = cellIndex(b); slack = cell * Self.diagonalStep }
        let rBits = r.bitPattern, limitExpanded = max(1, maxExpanded)
        var slot = cachedComponentSlot(rBits)
        if slot == nil && lastPathVersion == version && lastPathRadiusBits == rBits && cellCount <= 65_536 { slot = ensureComponents(r) }
        lastPathVersion = version; lastPathRadiusBits = rBits
        let end: Int
        var reached: Bool
        if let slot {
            let sl = componentCache[slot].labels[start]; var goalReachable = false
            if sl >= 0 { for g in goals where componentCache[slot].labels[g] == sl { goalReachable = true; break } }
            if sl >= 0 && !goalReachable && Int(componentCache[slot].sizes[Int(sl)]) <= limitExpanded {
                var scratch: [Int32] = []; swap(&scratch, &pathQueryScratch)
                closestCells(in: slot, label: sl, target: b, out: &scratch)
                if scratch.count == 1 {
                    let targetCell = Int(scratch[0]); swap(&scratch, &pathQueryScratch)
                    (end, _) = searchWithEdges(from: start, goals: [], singleGoal: targetCell, trackBest: false, aim: aim, slack: slack, target: b, slot: slot, maxExpanded: limitExpanded); reached = false
                } else {
                    swap(&scratch, &pathQueryScratch)
                    (end, reached) = searchWithEdges(from: start, goals: goals, singleGoal: goals.count == 1 ? goals[0] : -1, trackBest: true, aim: aim, slack: slack, target: b, slot: slot, maxExpanded: limitExpanded)
                }
            } else {
                let track = !(sl >= 0 && goalReachable && Int(componentCache[slot].sizes[Int(sl)]) <= limitExpanded)
                (end, reached) = searchWithEdges(from: start, goals: goals, singleGoal: goals.count == 1 ? goals[0] : -1, trackBest: track, aim: aim, slack: slack, target: b, slot: slot, maxExpanded: limitExpanded)
            }
        } else { (end, reached) = search(from: start, goals: goals, aim: aim, slack: slack, target: b, radius: r, maxExpanded: limitExpanded) }
        var chain = pathChain(end)
        if !reached && fa >= r && lastExpanded < limitExpanded {
            let alternatives = visibleCells(a, r, fa) { c in
                if let slot { return componentCache[slot].labels[c] != componentCache[slot].labels[start] }
                return visits[c].opened != searchGeneration
            }
            if let alternative = alternatives.first {
                let expanded = lastExpanded
                let result = search(from: alternative, goals: goals, aim: aim, slack: slack, target: b, radius: r, maxExpanded: limitExpanded - expanded, otherStarts: Array(alternatives.dropFirst()))
                lastExpanded += expanded
                let bestOffset = center(end) - b, alternativeOffset = center(result.end) - b
                if result.reached || alternativeOffset.x * alternativeOffset.x + alternativeOffset.y * alternativeOffset.y < bestOffset.x * bestOffset.x + bestOffset.y * bestOffset.y {
                    chain = pathChain(result.end)
                    reached = result.reached
                }
            }
        }
        var points: [SIMD2<Float>] = [a]
        for c in chain.reversed() {
            let p = center(c)
            if p != points[points.count - 1] { points.append(p) }
        }
        let exact = reached && !exits.isEmpty
        if exact && b != points[points.count - 1] { points.append(b) }
        let limit = work + max(0, smoothingWork)
        return LoomNavPath(points: smooth(points, r, limit: limit), reached: exact && b == to)
    }

    private func pathChain(_ end: Int) -> [Int] {
        var chain: [Int] = []
        var cursor = end
        while cursor >= 0 && chain.count < cellCount {
            chain.append(cursor)
            cursor = Int(visits[cursor].parent)
        }
        return chain
    }

    func smooth(_ points: [SIMD2<Float>], _ r: Float, limit: Int) -> [SIMD2<Float>] {
        guard points.count > 2 else { return points }
        let values = points.map { evaluate($0) }
        var out: [SIMD2<Float>] = [points[0]]
        var anchor = 0
        while anchor < points.count - 1 {
            var next = anchor + 1
            var j = anchor + 2
            while j < points.count, work < limit, segmentClear(points[anchor], points[j], r, values[anchor], values[j], limit: limit) {
                next = j
                j += 1
            }
            if points[next] != out[out.count - 1] { out.append(points[next]) }
            anchor = next
        }
        return out
    }

    @inline(__always) private func cachedComponentSlot(_ rBits: UInt32) -> Int? {
        if componentCacheVersion != version { return nil }
        if lastComponentSlot >= 0 && lastComponentSlot < componentCache.count && componentCache[lastComponentSlot].radiusBits == rBits {
            componentClock += 1; componentCache[lastComponentSlot].lastUse = componentClock; return lastComponentSlot
        }
        for idx in 0..<componentCache.count where componentCache[idx].radiusBits == rBits {
            componentClock += 1; componentCache[idx].lastUse = componentClock; lastComponentSlot = idx; return idx
        }
        return nil
    }
    private func monotonicDecision(start: Int, exits: [Int], radius r: Float) -> Bool? {
        if componentCacheVersion != version { return nil }
        for idx in 0..<componentCache.count {
            let er = componentCache[idx].radius, sl = componentCache[idx].labels[start]
            if er <= r { if sl < 0 { return false }; var m = false; for ex in exits where componentCache[idx].labels[ex] == sl { m = true; break }; if !m { return false } }
            if er >= r && sl >= 0 { for ex in exits where componentCache[idx].labels[ex] == sl { return true } }
        }
        return nil
    }
    private func ensureComponents(_ r: Float) -> Int {
        let rBits = r.bitPattern
        if componentCacheVersion != version { componentCache.removeAll(keepingCapacity: true); componentCacheVersion = version; lastComponentSlot = -1 }
        else if let idx = cachedComponentSlot(rBits) { return idx }
        let maxEntries = cellCount > 65536 ? 2 : 4, slot: Int
        if componentCache.count < maxEntries {
            componentCache.append(ComponentEntry(radiusBits: rBits, radius: r, lastUse: 0, labels: [], edges: [], passMask: [], safeMask: [], sizes: [], offsets: [], cells: []))
            slot = componentCache.count - 1
        } else {
            var evict = 0; for idx in 1..<componentCache.count where componentCache[idx].lastUse < componentCache[evict].lastUse { evict = idx }; slot = evict
        }
        let count = cellCount, cols = columns, rows = self.rows, colShift = columnShift, colMask = columnMask
        let wordCount = (count + 63) >> 6, clearance = self.clearance, steps = Steps(self, radius: r), diagSafe = steps.diagonal
        var passMask: [UInt64] = []; swap(&passMask, &componentCache[slot].passMask); if passMask.count != wordCount { passMask = [UInt64](repeating: 0, count: wordCount) }
        var safeMask: [UInt64] = []; swap(&safeMask, &componentCache[slot].safeMask); if safeMask.count != wordCount { safeMask = [UInt64](repeating: 0, count: wordCount) }
        for w in 0..<wordCount {
            let base = w << 6, limit = min(64, count - base); var pm: UInt64 = 0, sm: UInt64 = 0
            for b in 0..<limit { let cl = clearance[base &+ b]; if cl >= r { let bit: UInt64 = 1 &<< b; pm |= bit; if cl >= diagSafe { sm |= bit } } }
            passMask[w] = pm; safeMask[w] = sm
        }
        var labels: [Int32] = []; swap(&labels, &componentCache[slot].labels)
        if labels.count != count { labels = [Int32](repeating: -1, count: count) } else { for c in 0..<count { labels[c] = -1 } }
        var edges: [UInt8] = []; swap(&edges, &componentCache[slot].edges); edges.removeAll(keepingCapacity: true)
        var sizes: [Int32] = []; swap(&sizes, &componentCache[slot].sizes); sizes.removeAll(keepingCapacity: true)
        var offsets: [Int] = []; swap(&offsets, &componentCache[slot].offsets); offsets.removeAll(keepingCapacity: true)
        var cells: [Int32] = []; swap(&cells, &componentCache[slot].cells); cells.removeAll(keepingCapacity: true)
        if cells.capacity < count { cells.reserveCapacity(count) }
        var label: Int32 = 0
        let neighbours = Self.neighbours
        for w in 0..<wordCount {
            var bits = passMask[w]; if bits == 0 { continue }; let base = w << 6
            while bits != 0 {
                let b = bits.trailingZeroBitCount; bits &= bits &- 1; let seed = base &+ b; if labels[seed] >= 0 { continue }
                let startOffset = cells.count; offsets.append(startOffset); labels[seed] = label; cells.append(Int32(seed)); var head = startOffset
                while head < cells.count {
                    let c = Int(cells[head]), j = colShift >= 0 ? c >> colShift : c / cols, i = c - j * cols, room = clearance[c]
                    head &+= 1
                    for direction in 0..<8 {
                        let ni = i + neighbours[direction].0, nj = j + neighbours[direction].1
                        guard ni >= 0, ni < cols, nj >= 0, nj < rows else { continue }
                        let n = nj * cols + ni
                        guard labels[n] < 0, clearance[n] >= r else { continue }
                        guard steps.areOpen(room, clearance[n], direction: direction) || edgeClear(c, n, r) else { continue }
                        labels[n] = label
                        cells.append(Int32(n))
                    }
                }
                let cc = cells.count - startOffset; sizes.append(Int32(cc)); work += cc; label += 1
            }
        }
        offsets.append(cells.count); work += count; componentClock += 1; lastComponentSlot = slot
        componentCache[slot] = ComponentEntry(radiusBits: rBits, radius: r, lastUse: componentClock, labels: labels, edges: edges, passMask: passMask, safeMask: safeMask, sizes: sizes, offsets: offsets, cells: cells)
        return slot
    }
    private func ensureEdges(_ slot: Int, _ r: Float) {
        guard componentCache[slot].edges.isEmpty else { return }
        let count = cellCount, cols = columns, rows = self.rows, colShift = columnShift, colMask = columnMask
        let clearance = self.clearance, steps = Steps(self, radius: r)
        let passMask = componentCache[slot].passMask, safeMask = componentCache[slot].safeMask, wordCount = passMask.count
        var edges: [UInt8] = []; swap(&edges, &componentCache[slot].edges)
        if edges.count != count { edges = [UInt8](repeating: 0, count: count) } else { for c in 0..<count { edges[c] = 0 } }
        for w in 0..<wordCount {
            var bits = passMask[w]; if bits == 0 { continue }; let smW = safeMask[w], base = w << 6
            while bits != 0 {
                let b = bits.trailingZeroBitCount; bits &= bits &- 1
                let c = base &+ b, j = colShift >= 0 ? c >> colShift : c / cols, i = colShift >= 0 ? c & colMask : c - j * cols
                let cSafe = (smW & (1 &<< b)) != 0, room = clearance[c]
                if i + 1 < cols { let n = c &+ 1, nw = n >> 6, nb: UInt64 = 1 &<< (n & 63); if (passMask[nw] & nb) != 0 && ((cSafe && (safeMask[nw] & nb) != 0) || steps.areOpen(room, clearance[n], direction: 0) || edgeClear(c, n, r)) { edges[c] |= 1; edges[n] |= 2 } }
                if j + 1 < rows {
                    let n = c &+ cols, nw = n >> 6, nb: UInt64 = 1 &<< (n & 63)
                    if (passMask[nw] & nb) != 0 && ((cSafe && (safeMask[nw] & nb) != 0) || steps.areOpen(room, clearance[n], direction: 2) || edgeClear(c, n, r)) { edges[c] |= 4; edges[n] |= 8 }
                    if i + 1 < cols { let nd = n &+ 1, dw = nd >> 6, db: UInt64 = 1 &<< (nd & 63); if (passMask[dw] & db) != 0 && ((cSafe && (safeMask[dw] & db) != 0) || steps.areOpen(room, clearance[nd], direction: 4) || edgeClear(c, nd, r)) { edges[c] |= 16; edges[nd] |= 128 } }
                    if i > 0 { let nd = n &- 1, dw = nd >> 6, db: UInt64 = 1 &<< (nd & 63); if (passMask[dw] & db) != 0 && ((cSafe && (safeMask[dw] & db) != 0) || steps.areOpen(room, clearance[nd], direction: 5) || edgeClear(c, nd, r)) { edges[c] |= 32; edges[nd] |= 64 } }
                }
            }
        }
        componentCache[slot].edges = edges
    }
    @inline(__always) private func farTolerance(_ value: Float, _ radius: Float) -> Double {
        let far = max(abs(originX), abs(originZ), abs(originX + sizeX), abs(originZ + sizeZ), abs(value), abs(radius))
        return Double(far.ulp) * 8
    }
    @inline(__always) private func safelyInside(_ p: SIMD2<Float>, _ ci: Int, _ cj: Int, _ c: Int, _ r: Float) -> Bool {
        let raw = clearance[c], m = Double(raw) - Double(r) - farTolerance(raw, r); if m <= 0 { return false }
        let dx = Double(p.x) - Double(centerX(ci)), dz = Double(p.y) - Double(centerZ(cj))
        return m * m > (dx * dx + dz * dz) * 1.001
    }
    public func reachable(from: SIMD2<Float>, to: SIMD2<Float>, radius: Float) -> Bool {
        guard from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite else { return false }
        let r = self.radius(radius), a = clamp(from), b = clamp(to); guard b == to else { return false }
        if blocked.isEmpty { work += 2; return true }; if a == b { return evaluate(a) >= r }
        if let slot = cachedComponentSlot(r.bitPattern) {
            let ai = column(a.x), aj = row(a.y), ac = aj * columns + ai, bi = column(b.x), bj = row(b.y), bc = bj * columns + bi
            let la = componentCache[slot].labels[ac]
            if la >= 0 && la == componentCache[slot].labels[bc] && safelyInside(a, ai, aj, ac, r) && safelyInside(b, bi, bj, bc, r) { return true }
            let fb = evaluate(b); if fb < r { return false }; let fa = evaluate(a)
            if fa >= r { let dx = Double(b.x) - Double(a.x), dz = Double(b.y) - Double(a.y), m = Double(min(fa, fb)) - Double(r); if 4 * m * m >= dx * dx + dz * dz { return true } }
            let start = fa >= r && la >= 0 && safelyInside(a, ai, aj, ac, r) ? ac : startCell(a, r, fa)
            if let start {
                let sl = componentCache[slot].labels[start]
                if sl >= 0 && hasMatchingVisibleExit(b, r, fb, slot: slot, targetLabel: sl) { return true }
                if fa >= r && hasAlternativeConnection(a, b, r, fa, fb, slot: slot, excluding: sl) { return true }
            }
            return fa >= r && segmentClear(a, b, r, fa, fb)
        }
        let fb = evaluate(b); if fb < r { return false }; let fa = evaluate(a)
        if fa >= r && segmentClear(a, b, r, fa, fb) { return true }
        guard let start = startCell(a, r, fa) else { return false }
        let exits = visibleCells(b, r, fb); guard !exits.isEmpty else { return false }
        if let decided = monotonicDecision(start: start, exits: exits, radius: r) {
            if decided || fa < r { return decided }
            var undecided = false
            for c in visibleCells(a, r, fa) where c != start {
                if let alternate = monotonicDecision(start: c, exits: exits, radius: r) {
                    if alternate { return true }
                } else { undecided = true }
            }
            if !undecided { return false }
        }
        let slot = ensureComponents(r), sl = componentCache[slot].labels[start]
        if sl >= 0 && exits.contains(where: { componentCache[slot].labels[$0] == sl }) { return true }
        return fa >= r && hasMatchingStart(a, r, fa, exits: exits, slot: slot, excluding: sl)
    }
    private func hasAlternativeConnection(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ r: Float, _ fa: Float, _ fb: Float, slot: Int, excluding label: Int32) -> Bool {
        let ci = column(a.x), cj = row(a.y)
        for j in max(cj - 1, 0)...min(cj + 1, rows - 1) {
            for i in max(ci - 1, 0)...min(ci + 1, columns - 1) {
                let c = j * columns + i, target = componentCache[slot].labels[c]
                if target >= 0 && target != label && segmentClear(a, center(c), r, fa, clearance[c]) && hasMatchingVisibleExit(b, r, fb, slot: slot, targetLabel: target) { return true }
            }
        }
        return false
    }
    private func hasMatchingStart(_ p: SIMD2<Float>, _ r: Float, _ fp: Float, exits: [Int], slot: Int, excluding label: Int32) -> Bool {
        for c in exits {
            let target = componentCache[slot].labels[c]
            if target >= 0 && target != label && hasMatchingVisibleExit(p, r, fp, slot: slot, targetLabel: target) { return true }
        }
        return false
    }
    public func nearestFree(_ point: SIMD2<Float>, radius: Float) -> SIMD2<Float>? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let r = self.radius(radius), p = clamp(point)
        if open.isEmpty {
            let ci = column(p.x), cj = row(p.y), raw = clearance[cj * columns + ci], tol = farTolerance(raw, r), m = Double(raw) - Double(r)
            let dx = Double(p.x) - Double(centerX(ci)), dz = Double(p.y) - Double(centerZ(cj)), d2 = (dx * dx + dz * dz) * 1.001
            if m > tol { let sm = m - tol; if sm * sm > d2 { return p } }
            if m < -tol { let sm = -m - tol; if sm * sm > d2 { return nearestWalkable(p, r, ci: ci, cj: cj).map { center($0) } } }
        }
        if evaluate(p) >= r { return p }
        return nearestWalkable(p, r).map { center($0) }
    }
}
