enum SignatureKey {
    case rsa(modulus: [UInt8], exponent: [UInt8])
    case curve(SignatureCurve, point: [UInt8])
}

struct Modulus {
    typealias Limbs = [UInt64]

    let limbs: Limbs
    let one: Limbs
    private let square: Limbs
    private let inverse: UInt64

    init?(_ limbs: Limbs, plain: Bool = false) {
        let count = limbs.count
        guard count > 1, limbs[0] & 1 == 1, limbs[count - 1] != 0 else { return nil }
        self.limbs = limbs
        var inverse: UInt64 = 1
        for _ in 0..<6 { inverse = inverse &* (2 &- limbs[0] &* inverse) }
        self.inverse = 0 &- inverse
        let top = 63 - limbs[count - 1].leadingZeroBitCount
        var value = Limbs(repeating: 0, count: count)
        value[count - 1] = 1 << UInt64(top)
        for _ in top..<64 { value = Self.sum(value, value, limbs) }
        one = value
        if !plain {
            for _ in 0..<count { value = Self.sum(value, value, limbs) }
            for _ in 0..<6 { value = Self.multiply(value, value, limbs, self.inverse) }
        }
        square = value
    }

    static func limbs(_ bytes: [UInt8], count: Int) -> Limbs? {
        guard bytes.count <= count * 8 else { return nil }
        var result = Limbs(repeating: 0, count: count)
        for (index, byte) in bytes.reversed().enumerated() { result[index / 8] |= UInt64(byte) << UInt64(index % 8 * 8) }
        return result
    }

    static func less(_ a: Limbs, _ b: Limbs) -> Bool {
        for index in (0..<a.count).reversed() where a[index] != b[index] { return a[index] < b[index] }
        return false
    }

    static func difference(_ a: Limbs, _ b: Limbs) -> (Limbs, Bool) {
        var result = a
        var borrow: UInt64 = 0
        for index in 0..<a.count {
            let (first, low) = a[index].subtractingReportingOverflow(b[index])
            let (second, high) = first.subtractingReportingOverflow(borrow)
            result[index] = second
            borrow = low || high ? 1 : 0
        }
        return (result, borrow != 0)
    }

    static func total(_ a: Limbs, _ b: Limbs) -> (Limbs, Bool) {
        var result = a
        var carry: UInt64 = 0
        for index in 0..<a.count {
            let (first, low) = a[index].addingReportingOverflow(b[index])
            let (second, high) = first.addingReportingOverflow(carry)
            result[index] = second
            carry = low || high ? 1 : 0
        }
        return (result, carry != 0)
    }

    private static func reduce(_ value: Limbs, carry: Bool, _ limbs: Limbs) -> Limbs {
        let (result, borrow) = difference(value, limbs)
        return carry || !borrow ? result : value
    }

    private static func sum(_ a: Limbs, _ b: Limbs, _ limbs: Limbs) -> Limbs {
        let (result, carry) = total(a, b)
        return reduce(result, carry: carry, limbs)
    }

    func reduce(_ value: Limbs) -> Limbs { Self.reduce(value, carry: false, limbs) }

    func add(_ a: Limbs, _ b: Limbs) -> Limbs { Self.sum(a, b, limbs) }

    func subtract(_ a: Limbs, _ b: Limbs) -> Limbs {
        let (result, borrow) = Self.difference(a, b)
        return borrow ? Self.total(result, limbs).0 : result
    }

    func multiply(_ a: Limbs, _ b: Limbs) -> Limbs { Self.multiply(a, b, limbs, inverse) }

    private static func multiply(_ a: Limbs, _ b: Limbs, _ limbs: Limbs, _ inverse: UInt64) -> Limbs {
        let count = limbs.count
        var total = Limbs(repeating: 0, count: count)
        var extra: UInt64 = 0
        for row in 0..<count {
            let digit = a[row]
            var (carry, low) = accumulate(digit, b[0], total[0], 0)
            let factor = low &* inverse
            var (second, _) = accumulate(factor, limbs[0], low, 0)
            for index in 1..<count {
                (carry, low) = accumulate(digit, b[index], total[index], carry)
                (second, total[index - 1]) = accumulate(factor, limbs[index], low, second)
            }
            let (top, over) = extra.addingReportingOverflow(carry)
            let (last, more) = top.addingReportingOverflow(second)
            total[count - 1] = last
            extra = (over ? 1 : 0) + (more ? 1 : 0)
        }
        return reduce(total, carry: extra != 0, limbs)
    }

    @inline(__always)
    private static func accumulate(_ a: UInt64, _ b: UInt64, _ base: UInt64, _ carry: UInt64) -> (UInt64, UInt64) {
        var (high, low) = a.multipliedFullWidth(by: b)
        var over: Bool
        (low, over) = low.addingReportingOverflow(base)
        if over { high &+= 1 }
        (low, over) = low.addingReportingOverflow(carry)
        if over { high &+= 1 }
        return (high, low)
    }

    func enter(_ value: Limbs) -> Limbs { multiply(value, square) }

    func leave(_ value: Limbs) -> Limbs {
        var unit = Limbs(repeating: 0, count: limbs.count)
        unit[0] = 1
        return multiply(value, unit)
    }

    func inverse(_ value: Limbs) -> Limbs {
        var a = value, b = limbs, x = [1] + Limbs(repeating: 0, count: limbs.count - 1), y = Limbs(repeating: 0, count: limbs.count)
        var isZero = value == y
        while !isZero {
            while a[0] & 1 == 0 {
                let zeros = UInt64(min(63, a[0].trailingZeroBitCount))
                for index in 0..<a.count - 1 { a[index] = a[index] >> zeros | a[index + 1] << (64 - zeros) }
                a[a.count - 1] >>= zeros
                halve(&x, zeros)
            }
            if Self.less(a, b) {
                swap(&a, &b)
                swap(&x, &y)
            }
            isZero = Self.subtract(b, from: &a).isZero
            if Self.subtract(y, from: &x).borrow {
                var carry: UInt64 = 0
                for index in x.indices { (carry, x[index]) = Self.accumulate(limbs[index], 1, x[index], carry) }
            }
        }
        return y
    }

    private static func subtract(_ other: Limbs, from value: inout Limbs) -> (borrow: Bool, isZero: Bool) {
        var borrow = false, all: UInt64 = 0
        for index in value.indices {
            let (first, low) = value[index].subtractingReportingOverflow(other[index]), (word, high) = first.subtractingReportingOverflow(borrow ? 1 : 0)
            value[index] = word
            all |= word
            borrow = low || high
        }
        return (borrow, all == 0)
    }

    private func halve(_ value: inout Limbs, _ times: UInt64) {
        let factor = value[0] &* inverse & (1 << times - 1)
        var (carry, low) = Self.accumulate(factor, limbs[0], value[0], 0)
        for index in 1..<value.count {
            let word: UInt64
            (carry, word) = Self.accumulate(factor, limbs[index], value[index], carry)
            value[index - 1] = low >> times | word << (64 - times)
            low = word
        }
        value[value.count - 1] = low >> times | carry << (64 - times)
    }

    func power(_ base: Limbs, _ exponent: Limbs) -> Limbs {
        var result = one
        var started = false
        for index in (0..<(exponent.count * 64)).reversed() {
            if started { result = multiply(result, result) }
            guard exponent[index / 64] >> UInt64(index % 64) & 1 == 1 else { continue }
            result = started ? multiply(result, base) : base
            started = true
        }
        return result
    }
}

enum RSASignature {
    private static let digestInfo: [UInt8] = [
        0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20
    ]

    static func verify(_ signature: [UInt8], digest: [UInt8], modulus: [UInt8], exponent: [UInt8]) -> Bool {
        let size = modulus.count
        guard (128...1024).contains(size), size > 128 || modulus[0] >= 0x80, signature.count == size, digest.count == 32, exponent.last.map({ $0 & 1 == 1 }) == true,
              let limbs = Modulus.limbs(modulus, count: (size + 7) / 8), let ring = Modulus(limbs, plain: true),
              let value = Modulus.limbs(signature, count: limbs.count), Modulus.less(value, limbs),
              let power = Modulus.limbs(exponent, count: 1), power != [1],
              let expected = Modulus.limbs([0, 1] + [UInt8](repeating: 0xff, count: size - 54) + [0] + digestInfo + digest, count: limbs.count)
        else { return false }
        let half = ring.power(shifted(value, limbs), [power[0] >> 1])
        return ring.multiply(ring.multiply(half, half), value) == expected
    }

    private static func shifted(_ value: [UInt64], _ limbs: [UInt64]) -> [UInt64] {
        let count = limbs.count, shift = UInt64(limbs[count - 1].leadingZeroBitCount)
        func top(_ high: UInt64, _ low: UInt64) -> UInt64 { high << shift | low >> (64 - shift) }
        let divisor = top(limbs[count - 1], limbs[count - 2])
        var rest = value
        for _ in 0..<count {
            let high = top(rest[count - 1], rest[count - 2]), low = top(rest[count - 2], rest[count - 3])
            let digit = divisor == .max ? high : (divisor + 1).dividingFullWidth((high, low)).quotient
            var borrow: UInt64 = 0, previous: UInt64 = 0
            for index in 0..<count {
                let product = digit.multipliedFullWidth(by: limbs[index])
                let (part, over) = product.low.addingReportingOverflow(borrow)
                let (word, under) = previous.subtractingReportingOverflow(part)
                previous = rest[index]
                rest[index] = word
                borrow = product.high
                if over { borrow &+= 1 }
                if under { borrow &+= 1 }
            }
            var extra = previous &- borrow
            while extra != 0 || !Modulus.less(rest, limbs) {
                let (next, under) = Modulus.difference(rest, limbs)
                rest = next
                if under { extra &-= 1 }
            }
        }
        return rest
    }
}

enum SignatureCurve {
    case p256, p384, p521

    static func named(_ identifier: [UInt8]) -> SignatureCurve? {
        switch identifier {
        case [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07]: return .p256
        case [0x2b, 0x81, 0x04, 0x00, 0x22]: return .p384
        case [0x2b, 0x81, 0x04, 0x00, 0x23]: return .p521
        default: return nil
        }
    }

    func verify(r: [UInt8], s: [UInt8], digest: [UInt8], point: [UInt8]) -> Bool {
        switch self {
        case .p256: return group256?.verify(r: r, s: s, digest: digest, point: point) ?? false
        case .p384: return group384?.verify(r: r, s: s, digest: digest, point: point) ?? false
        case .p521: return group521?.verify(r: r, s: s, digest: digest, point: point) ?? false
        }
    }
}

private let group256 = CurveGroup<P256Field>(
    size: 32,
    order: [0xf3b9_cac2_fc63_2551, 0xbce6_faad_a717_9e84, 0xffff_ffff_ffff_ffff, 0xffff_ffff_0000_0000],
    b: [0x3bce_3c3e_27d2_604b, 0x651d_06b0_cc53_b0f6, 0xb3eb_bd55_7698_86bc, 0x5ac6_35d8_aa3a_93e7],
    x: [0xf4a1_3945_d898_c296, 0x7703_7d81_2deb_33a0, 0xf8bc_e6e5_63a4_40f2, 0x6b17_d1f2_e12c_4247],
    y: [0xcbb6_4068_37bf_51f5, 0x2bce_3357_6b31_5ece, 0x8ee7_eb4a_7c0f_9e16, 0x4fe3_42e2_fe1a_7f9b])
private let group384 = CurveGroup<P384Field>(
    size: 48,
    order: [0xecec_196a_ccc5_2973, 0x581a_0db2_48b0_a77a, 0xc763_4d81_f437_2ddf] + [UInt64](repeating: .max, count: 3),
    b: [0x2a85_c8ed_d3ec_2aef, 0xc656_398d_8a2e_d19d, 0x0314_088f_5013_875a, 0x181d_9c6e_fe81_4112, 0x988e_056b_e3f8_2d19, 0xb331_2fa7_e23e_e7e4],
    x: [0x3a54_5e38_7276_0ab7, 0x5502_f25d_bf55_296c, 0x59f7_41e0_8254_2a38, 0x6e1d_3b62_8ba7_9b98, 0x8eb1_c71e_f320_ad74, 0xaa87_ca22_be8b_0537],
    y: [0x7a43_1d7c_90ea_0e5f, 0x0a60_b1ce_1d7e_819d, 0xe9da_3113_b5f0_b8c0, 0xf8f4_1dbd_289a_147c, 0x5d9e_98bf_9292_dc29, 0x3617_de4a_9626_2c6f])
private let group521 = CurveGroup<P521Field>(
    size: 66,
    order: [0xbb6f_b71e_9138_6409, 0x3bb5_c9b8_899c_47ae, 0x7fcc_0148_f709_a5d0, 0x5186_8783_bf2f_966b, 0xffff_ffff_ffff_fffa, .max, .max, .max, 0x1ff],
    b: [0xef45_1fd4_6b50_3f00, 0x3573_df88_3d2c_34f1, 0x1652_c0bd_3bb1_bf07, 0x5619_3951_ec7e_937b, 0xb8b4_8991_8ef1_09e1, 0xa2da_725b_99b3_15f3,
        0x929a_21a0_b685_40ee, 0x953e_b961_8e1c_9a1f, 0x51],
    x: [0xf97e_7e31_c2e5_bd66, 0x3348_b3c1_856a_429b, 0xfe1d_c127_a2ff_a8de, 0xa14b_5e77_efe7_5928, 0xf828_af60_6b4d_3dba, 0x9c64_8139_053f_b521,
        0x9e3e_cb66_2395_b442, 0x858e_06b7_0404_e9cd, 0xc6],
    y: [0x88be_9476_9fd1_6650, 0x353c_7086_a272_c240, 0xc550_b901_3fad_0761, 0x97ee_7299_5ef4_2640, 0x17af_bd17_273e_662c, 0x98f5_4449_579b_4468,
        0x5c8a_5fb4_2c7d_1bd9, 0x3929_6a78_9a3b_c004, 0x118])

private struct CurveGroup<Field: CurveField> {
    private struct Point {
        let x, y, z: Field
    }

    private struct Entry {
        let point: Point
        let square, cube: Field

        init(_ point: Point) {
            self.point = point
            square = point.z.squared
            cube = square * point.z
        }
    }

    private let size: Int
    private let order: Modulus
    private let b: Field
    private var table: [Point] = []

    init?(size: Int, order: [UInt64], b: [UInt64], x: [UInt64], y: [UInt64]) {
        guard let order = Modulus(order) else { return nil }
        self.size = size
        self.order = order
        self.b = Field(b)
        table = flat(odd(Point(x: Field(x), y: Field(y), z: .one), 32))
    }

    func verify(r: [UInt8], s: [UInt8], digest: [UInt8], point: [UInt8]) -> Bool {
        let count = Field.prime.count, zero = [UInt64](repeating: 0, count: count), unit = [1] + zero.dropLast()
        guard let key = decode(point), let r = Modulus.limbs(r, count: count), let s = Modulus.limbs(s, count: count),
              let hash = Modulus.limbs(digest, count: count),
              r != zero, s != zero, Modulus.less(r, order.limbs), Modulus.less(s, order.limbs) else { return false }
        let inverse = order.enter(order.inverse(s))
        guard order.multiply(s, inverse) == unit else { return false }
        let first = order.multiply(order.reduce(hash), inverse), second = order.multiply(r, inverse)
        let entries = odd(key, 8).map(Entry.init), digits = [signed(first, 7), signed(second, 5)]
        var sum = Point(x: .one, y: .one, z: .zero)
        for bit in (0...(size * 8)).reversed() {
            if sum.z != .zero { sum = double(sum) }
            if digits[0][bit] != 0 {
                let digit = digits[0][bit], entry = table[abs(digit) / 2]
                sum = add(sum, Point(x: entry.x, y: digit > 0 ? entry.y : .zero - entry.y, z: .one), nil)
            }
            if digits[1][bit] != 0 {
                let digit = digits[1][bit], entry = entries[abs(digit) / 2], point = entry.point
                sum = add(sum, Point(x: point.x, y: digit > 0 ? point.y : .zero - point.y, z: point.z), entry)
            }
        }
        guard sum.z != .zero else { return false }
        let scale = sum.z.squared
        if Field(r) * scale == sum.x { return true }
        let (other, carry) = Modulus.total(r, order.limbs)
        return !carry && Modulus.less(other, Field.prime) && Field(other) * scale == sum.x
    }

    private func odd(_ point: Point, _ count: Int) -> [Point] {
        let step = double(point)
        var result = [point]
        let entry = Entry(step)
        for index in 1..<count { result.append(add(result[index - 1], step, entry)) }
        return result
    }

    private func flat(_ points: [Point]) -> [Point] {
        var products = [Field.one], result = points
        for point in points { products.append(products[products.count - 1] * point.z) }
        var inverse = products[points.count].inverse
        for index in points.indices.reversed() {
            let z = inverse * products[index], zz = z.squared
            inverse = inverse * points[index].z
            result[index] = Point(x: points[index].x * zz, y: points[index].y * (zz * z), z: .one)
        }
        return result
    }

    private func signed(_ value: [UInt64], _ width: Int) -> [Int] {
        var result = [Int](repeating: 0, count: size * 8 + 1)
        var carry = 0, bit = 0
        func at(_ index: Int) -> Int { index < size * 8 ? Int(value[index / 64] >> UInt64(index % 64) & 1) : 0 }
        while bit <= size * 8 {
            guard at(bit) + carry == 1 else { bit += 1; continue }
            var digit = carry
            for index in 0..<width { digit += at(bit + index) << index }
            carry = digit >> (width - 1)
            result[bit] = digit - carry << width
            bit += width
        }
        return result
    }

    private func decode(_ bytes: [UInt8]) -> Point? {
        let count = Field.prime.count
        guard bytes.count == 1 + 2 * size, bytes[0] == 4,
              let x = Modulus.limbs(Array(bytes[1...size]), count: count), let y = Modulus.limbs(Array(bytes[(size + 1)...]), count: count),
              Modulus.less(x, Field.prime), Modulus.less(y, Field.prime) else { return nil }
        let point = Point(x: Field(x), y: Field(y), z: .one)
        return point.y.squared == point.x.squared * point.x - point.x.tripled + b ? point : nil
    }

    private func double(_ p: Point) -> Point {
        let zz = p.z.squared, yy = p.y.squared, four = (p.x * yy).doubled.doubled
        let slope = ((p.x - zz) * (p.x + zz)).tripled
        let x = slope.squared - four.doubled
        return Point(x: x, y: slope * (four - x) - yy.squared.doubled.doubled.doubled, z: (p.y * p.z).doubled)
    }

    private func add(_ p: Point, _ q: Point, _ entry: Entry?) -> Point {
        if p.z == .zero { return q }
        let pp = p.z.squared, left = entry.map { p.x * $0.square } ?? p.x, top = entry.map { p.y * $0.cube } ?? p.y
        let width = q.x * pp - left, height = q.y * (p.z * pp) - top
        if width == .zero { return height == .zero ? double(p) : Point(x: .one, y: .one, z: .zero) }
        let square = width.squared, cube = square * width, middle = left * square
        let x = height.squared - cube - middle.doubled
        return Point(x: x, y: height * (middle - x) - top * cube, z: (entry == nil ? p.z : p.z * q.z) * width)
    }
}
