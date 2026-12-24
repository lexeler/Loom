typealias SoundLanes = SIMD4<Float>

extension Array where Element: SIMDScalar {
    @inline(__always)
    subscript(four start: Int) -> SIMD4<Element> {
        get {
            precondition(start >= 0 && start < count - 3)
            return SIMD4(self[start], self[start &+ 1], self[start &+ 2], self[start &+ 3])
        }
        set {
            precondition(start >= 0 && start < count - 3)
            self[start] = newValue[0]
            self[start &+ 1] = newValue[1]
            self[start &+ 2] = newValue[2]
            self[start &+ 3] = newValue[3]
        }
    }

    @inline(__always)
    subscript(eight start: Int) -> SIMD8<Element> {
        get {
            precondition(start >= 0 && start < count - 7)
            return SIMD8(self[start], self[start &+ 1], self[start &+ 2], self[start &+ 3], self[start &+ 4], self[start &+ 5], self[start &+ 6], self[start &+ 7])
        }
        set {
            precondition(start >= 0 && start < count - 7)
            self[start] = newValue[0]
            self[start &+ 1] = newValue[1]
            self[start &+ 2] = newValue[2]
            self[start &+ 3] = newValue[3]
            self[start &+ 4] = newValue[4]
            self[start &+ 5] = newValue[5]
            self[start &+ 6] = newValue[6]
            self[start &+ 7] = newValue[7]
        }
    }
}

extension [Float] {
    var lanes: [SoundLanes] { stride(from: 0, to: count, by: 4).map { self[four: $0] } }

    func stays(within limit: Float) -> Bool {
        let room = UInt32(Int32.max) - limit.bitPattern
        var signs = SIMD8<UInt32>.zero, place = 0
        while place + 8 <= count {
            precondition(place < count - 7)
            let bits = SIMD8(
                self[place].bitPattern, self[place &+ 1].bitPattern, self[place &+ 2].bitPattern, self[place &+ 3].bitPattern,
                self[place &+ 4].bitPattern, self[place &+ 5].bitPattern, self[place &+ 6].bitPattern, self[place &+ 7].bitPattern
            )
            signs |= (bits & 0x7fff_ffff) &+ room
            place += 8
        }
        var sign = signs[0] | signs[1] | signs[2] | signs[3] | signs[4] | signs[5] | signs[6] | signs[7]
        while place < count {
            sign |= (self[place].bitPattern & 0x7fff_ffff) &+ room
            place += 1
        }
        return sign >> 31 == 0
    }

    mutating func fill(from samples: [Int32], _ count: Int, shiftedBy spare: Int32) {
        let shift = SIMD8<Int32>(repeating: spare)
        var place = 0
        while place + 8 <= count {
            self[eight: place] = SIMD8<Float>(samples[eight: place] &<< shift) * 0x1p-31
            place += 8
        }
        while place < count {
            self[place] = Float(samples[place] << spare) * 0x1p-31
            place += 1
        }
    }
}
