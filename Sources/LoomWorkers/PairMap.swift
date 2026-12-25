@usableFromInline package struct PairMap {
    @usableFromInline var keys: [UInt64]
    @usableFromInline var values: [Int32]
    @usableFromInline var mask: Int
    @usableFromInline var count = 0
    @inlinable static var empty: UInt64 { .max }

    @inlinable package init(capacity: Int = 256) {
        var n = 16
        while n < capacity * 2 { n <<= 1 }
        keys = Array(repeating: PairMap.empty, count: n)
        values = Array(repeating: -1, count: n)
        mask = n - 1
    }

    @inlinable package var bytes: Int { (mask + 1) * 12 }

    @inlinable @inline(__always) static func hash(_ k: UInt64) -> Int {
        var x = k &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 29
        return Int(truncatingIfNeeded: x)
    }

    @inlinable @inline(__always) package func find(_ k: UInt64) -> Int32 {
        var i = PairMap.hash(k) & mask
        while true {
            let s = keys[i]
            if s == k { return values[i] }
            if s == PairMap.empty { return -1 }
            i = (i + 1) & mask
        }
    }

    @inlinable package mutating func insert(_ k: UInt64, _ v: Int32) {
        if (count + 1) * 2 > mask + 1 { rehash((mask + 1) * 2) }
        var i = PairMap.hash(k) & mask
        while keys[i] != PairMap.empty && keys[i] != k { i = (i + 1) & mask }
        if keys[i] == PairMap.empty { count += 1 }
        keys[i] = k
        values[i] = v
    }

    @inlinable @inline(__always) package mutating func update(_ k: UInt64, _ v: Int32) {
        var i = PairMap.hash(k) & mask
        while keys[i] != k {
            if keys[i] == PairMap.empty { return }
            i = (i + 1) & mask
        }
        values[i] = v
    }

    @inlinable package mutating func remove(_ k: UInt64) {
        var i = PairMap.hash(k) & mask
        while keys[i] != k {
            if keys[i] == PairMap.empty { return }
            i = (i + 1) & mask
        }
        count -= 1
        var j = i
        while true {
            j = (j + 1) & mask
            if keys[j] == PairMap.empty { break }
            let home = PairMap.hash(keys[j]) & mask
            let between = i <= j ? (i < home && home <= j) : (i < home || home <= j)
            if between { continue }
            keys[i] = keys[j]
            values[i] = values[j]
            i = j
        }
        keys[i] = PairMap.empty
        values[i] = -1
    }

    @inlinable mutating func rehash(_ n: Int) {
        let oldKeys = keys, oldValues = values, oldSize = mask + 1
        keys = Array(repeating: PairMap.empty, count: n)
        values = Array(repeating: -1, count: n)
        mask = n - 1
        count = 0
        for i in 0..<oldSize where oldKeys[i] != PairMap.empty { insert(oldKeys[i], oldValues[i]) }
    }
}

@inlinable @inline(__always) package func pairKey(_ a: Int32, _ b: Int32) -> UInt64 {
    a < b ? UInt64(UInt32(a)) << 32 | UInt64(UInt32(b)) : UInt64(UInt32(b)) << 32 | UInt64(UInt32(a))
}
