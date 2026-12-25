import Foundation
import LoomWorkers

public typealias V2 = SIMD2<Float>

@inline(__always) func dot(_ a: V2, _ b: V2) -> Float { a.x * b.x + a.y * b.y }
@inline(__always) func cross(_ a: V2, _ b: V2) -> Float { a.x * b.y - a.y * b.x }
@inline(__always) func cross(_ s: Float, _ v: V2) -> V2 { V2(-s * v.y, s * v.x) }
@inline(__always) func cross(_ v: V2, _ s: Float) -> V2 { V2(s * v.y, -s * v.x) }
@inline(__always) func lengthSquared(_ v: V2) -> Float { v.x * v.x + v.y * v.y }
@inline(__always) func length(_ v: V2) -> Float { (v.x * v.x + v.y * v.y).squareRoot() }
@inline(__always) func leftPerp(_ v: V2) -> V2 { V2(-v.y, v.x) }
@inline(__always) func rightPerp(_ v: V2) -> V2 { V2(v.y, -v.x) }

@inline(__always) func normalize(_ v: V2) -> V2 {
    let l = length(v)
    return l < 1e-12 ? V2(0, 0) : v / l
}

@inline(__always) func rotate(_ q: V2, _ v: V2) -> V2 { V2(q.x * v.x - q.y * v.y, q.y * v.x + q.x * v.y) }
@inline(__always) func invRotate(_ q: V2, _ v: V2) -> V2 { V2(q.x * v.x + q.y * v.y, -q.y * v.x + q.x * v.y) }
@inline(__always) func mulRot(_ q: V2, _ r: V2) -> V2 { V2(q.x * r.x - q.y * r.y, q.y * r.x + q.x * r.y) }
@inline(__always) func invMulRot(_ q: V2, _ r: V2) -> V2 { V2(q.x * r.x + q.y * r.y, q.x * r.y - q.y * r.x) }
@inline(__always) func rotation(_ angle: Float) -> V2 { V2(cos(angle), sin(angle)) }
@inline(__always) func angle(of q: V2) -> Float { atan2(q.y, q.x) }

@inline(__always) func integrateRotation(_ q: V2, _ a: Float) -> V2 {
    let q2 = V2(q.x - a * q.y, q.y + a * q.x)
    let m = length(q2)
    return m > 0 ? q2 / m : V2(1, 0)
}

@inline(__always) func relativeAngle(_ b: V2, _ a: V2) -> Float {
    let s = b.y * a.x - b.x * a.y
    let c = b.x * a.x + b.y * a.y
    return atan2(s, c)
}

@inline(__always) func nlerpRotation(_ a: V2, _ b: V2, _ t: Float) -> V2 { normalize(a + (b - a) * t) }
@inline(__always) func evenRotation(_ a: V2, _ b: V2, _ t: Float) -> V2 { mulRot(a, rotation(relativeAngle(b, a) * t)) }

public struct P2Transform: Equatable {
    public var p: V2
    public var q: V2
    public init(p: V2 = .zero, q: V2 = V2(1, 0)) { self.p = p; self.q = q }
    public var angle: Float { atan2(q.y, q.x) }
    @inline(__always) func apply(_ v: V2) -> V2 { p + rotate(q, v) }
    @inline(__always) func invApply(_ v: V2) -> V2 { invRotate(q, v - p) }
}

@inline(__always) func invMulTransforms(_ a: P2Transform, _ b: P2Transform) -> P2Transform {
    P2Transform(p: invRotate(a.q, b.p - a.p), q: invMulRot(a.q, b.q))
}

public struct P2AABB: Equatable, BoundingBox {
    public var lower: V2
    public var upper: V2
    public init(lower: V2, upper: V2) { self.lower = lower; self.upper = upper }
    @usableFromInline @inline(__always) package func overlaps(_ b: P2AABB) -> Bool {
        !(b.lower.x > upper.x || b.lower.y > upper.y || lower.x > b.upper.x || lower.y > b.upper.y)
    }
    @usableFromInline @inline(__always) package func contains(_ b: P2AABB) -> Bool {
        lower.x <= b.lower.x && lower.y <= b.lower.y && b.upper.x <= upper.x && b.upper.y <= upper.y
    }
    @usableFromInline @inline(__always) package func union(_ b: P2AABB) -> P2AABB { P2AABB(lower: vmin(lower, b.lower), upper: vmax(upper, b.upper)) }
    @usableFromInline @inline(__always) package var cost: Float { 2 * ((upper.x - lower.x) + (upper.y - lower.y)) }
    @inline(__always) func inflated(_ m: Float) -> P2AABB { P2AABB(lower: lower - V2(m, m), upper: upper + V2(m, m)) }
}

typealias P2Softness = ContactSoftness
typealias P2PairMap = PairMap

struct P2Buffer<T> {
    private(set) var base: UnsafeMutablePointer<T>
    private(set) var count: Int = 0
    private(set) var capacity: Int

    init(capacity: Int = 16) {
        self.capacity = max(capacity, 4)
        base = UnsafeMutablePointer<T>.allocate(capacity: self.capacity)
    }

    func free() { base.deallocate() }

    subscript(i: Int) -> T {
        @inline(__always) get {
            precondition(UInt(bitPattern: i) < UInt(count))
            return base[i]
        }
        @inline(__always) nonmutating _modify {
            precondition(UInt(bitPattern: i) < UInt(count))
            yield &base[i]
        }
    }

    subscript(i: Int32) -> T {
        @inline(__always) get { self[Int(i)] }
        @inline(__always) nonmutating set { self[Int(i)] = newValue }
    }

    @inline(__always) mutating func append(_ x: T) {
        if count == capacity { grow(capacity * 2) }
        (base + count).initialize(to: x)
        count += 1
    }

    mutating func reserve(_ n: Int) { if n > capacity { grow(max(n, capacity * 2)) } }

    mutating func resize(_ n: Int, _ fill: T) {
        reserve(n)
        if n > count { (base + count).initialize(repeating: fill, count: n - count) }
        count = n
    }

    @inline(__always) mutating func removeAll() { count = 0 }

    @inline(__always) mutating func removeLast() { count -= 1 }

    @inline(__always) mutating func swapRemove(_ i: Int) {
        count -= 1
        if i != count { base[i] = base[count] }
    }

    private mutating func grow(_ n: Int) {
        let p = UnsafeMutablePointer<T>.allocate(capacity: n)
        p.moveInitialize(from: base, count: count)
        base.deallocate()
        base = p
        capacity = n
    }

    var bytes: Int { capacity * MemoryLayout<T>.stride }
}
