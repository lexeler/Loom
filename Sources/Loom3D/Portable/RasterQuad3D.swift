import LoomSIMD

struct RasterQuad3D {
    var x: F4
    var y: F4
    var z: F4

    @inline(__always)
    init(_ x: F4, _ y: F4, _ z: F4) { (self.x, self.y, self.z) = (x, y, z) }

    @inline(__always)
    init(_ v: F4) { self.init(F4(repeating: v.x), F4(repeating: v.y), F4(repeating: v.z)) }

    @inline(never)
    init(_ a: F3, _ b: F3, _ c: F3, shares: RasterQuad3D) {
        self.init(shares.mixed(a.x, b.x, c.x), shares.mixed(a.y, b.y, c.y), shares.mixed(a.z, b.z, c.z))
    }

    @inline(__always)
    func mixed(_ a: Float, _ b: Float, _ c: Float) -> F4 { x * F4(repeating: a) + y * F4(repeating: b) + z * F4(repeating: c) }

    @inline(__always)
    subscript(i: Int) -> F3 { F3(x[i], y[i], z[i]) }

    @inline(__always)
    var first: F4 { F4(x.x, y.x, z.x, 0) }

    @inline(__always)
    static func + (a: Self, b: Self) -> Self { Self(a.x + b.x, a.y + b.y, a.z + b.z) }

    @inline(__always)
    static func - (a: Self, b: Self) -> Self { Self(a.x - b.x, a.y - b.y, a.z - b.z) }

    @inline(__always)
    static func * (a: Self, b: Self) -> Self { Self(a.x * b.x, a.y * b.y, a.z * b.z) }

    @inline(__always)
    static func * (a: Self, b: F4) -> Self { Self(a.x * b, a.y * b, a.z * b) }

    @inline(__always)
    static func / (a: Self, b: F4) -> Self { Self(a.x / b, a.y / b, a.z / b) }

    @inline(__always)
    static prefix func - (a: Self) -> Self { Self(-a.x, -a.y, -a.z) }

    @inline(__always)
    func turned(where turns: SIMDMask<SIMD4<Int32>>) -> Self {
        Self(x.replacing(with: -x, where: turns), y.replacing(with: -y, where: turns), z.replacing(with: -z, where: turns))
    }

    @inline(__always)
    func dot(_ other: Self) -> F4 { x * other.x + y * other.y + z * other.z }

    @inline(__always)
    var magnitude: Self {
        Self(x.replacing(with: -x, where: x .< 0), y.replacing(with: -y, where: y .< 0), z.replacing(with: -z, where: z .< 0))
    }

    @inline(__always)
    func cross(_ other: Self) -> Self { Self(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x) }

    @inline(__always)
    func lower(_ other: Self) -> Self { Self(pointwiseMin(x, other.x), pointwiseMin(y, other.y), pointwiseMin(z, other.z)) }

    @inline(__always)
    func higher(_ other: Self) -> Self { Self(pointwiseMax(x, other.x), pointwiseMax(y, other.y), pointwiseMax(z, other.z)) }

    @inline(never)
    var unit: Self {
        let squared = dot(self)
        return self / F4(repeating: 1).replacing(with: squared.squareRoot(), where: squared .> 0)
    }
}

struct RasterPoint3D {
    var x: F4
    var y: F4

    @inline(__always)
    init(_ x: F4, _ y: F4) { (self.x, self.y) = (x, y) }

    @inline(__always)
    init(_ v: SIMD2<Float>) { self.init(F4(repeating: v.x), F4(repeating: v.y)) }

    @inline(__always)
    subscript(i: Int) -> SIMD2<Float> { SIMD2(x[i], y[i]) }
}

extension SIMDMask where Storage == SIMD4<Int32> {
    @inline(__always)
    var only: Int? {
        let bits = Storage.zero.replacing(with: Storage(1, 2, 4, 8), where: self).wrappedSum()
        return bits > 0 && bits & (bits - 1) == 0 ? bits.trailingZeroBitCount : nil
    }
}

extension SIMD4 where Scalar == Float {
    private static var shift: Float { 12_582_912 }

    @inline(__always)
    func atLeast(_ least: Self) -> Self { least.replacing(with: self, where: self .> least) }

    @inline(__always)
    func atLeast(_ least: Float) -> Self { atLeast(Self(repeating: least)) }

    @inline(__always)
    func atMost(_ most: Self) -> Self { most.replacing(with: self, where: self .< most) }

    @inline(__always)
    func atMost(_ most: Float) -> Self { atMost(Self(repeating: most)) }

    @inline(__always)
    func within(_ most: Self) -> Self { atLeast(0).atMost(most) }

    @inline(__always)
    func within(_ most: Float) -> Self { within(Self(repeating: most)) }

    @inline(__always)
    var wholeBelow: Self {
        let near = self + Self.shift - Self.shift
        return near.replacing(with: near - 1, where: near .> self)
    }

    @inline(__always)
    var smallInteger: SIMD4<Int32> {
        let near = self + Self.shift
        return SIMD4<Int32>(Int32(bitPattern: near.x.bitPattern), Int32(bitPattern: near.y.bitPattern),
                            Int32(bitPattern: near.z.bitPattern), Int32(bitPattern: near.w.bitPattern)) &- 0x4B40_0000
    }

    @inline(__always)
    init(small v: SIMD4<UInt32>) {
        let bits = v | 0x4B00_0000
        self = Self(Float(bitPattern: bits.x), Float(bitPattern: bits.y), Float(bitPattern: bits.z), Float(bitPattern: bits.w)) - 8_388_608
    }
}
