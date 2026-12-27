public struct LoomParticleRandom: RandomNumberGenerator {
    @usableFromInline var state: UInt64

    @inlinable
    public init(_ seed: UInt64) { state = seed }

    @inlinable
    public init(_ seed: UInt64 = 0, stream: Int = 0, number: Int) {
        state = seed ^ UInt64(bitPattern: Int64(stream)) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(number)) &* 0xD1B5_4A32_D192_ED03
    }

    @inlinable
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    @inlinable
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    @inlinable
    public mutating func spread() -> Double { unit() * 2 - 1 }
}
