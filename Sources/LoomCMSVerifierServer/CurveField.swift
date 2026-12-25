protocol CurveField: Equatable {
    static var prime: [UInt64] { get }
    static var zero: Self { get }
    static var one: Self { get }

    init(_ words: [UInt64])
    var squared: Self { get }
    static func + (left: Self, right: Self) -> Self
    static func - (left: Self, right: Self) -> Self
    static func * (left: Self, right: Self) -> Self
}

extension CurveField {
    var doubled: Self { self + self }
    var tripled: Self { self + self + self }

    var inverse: Self {
        var result = Self.one
        for bit in (0..<Self.prime.count * 64).reversed() {
            result = result.squared
            let word = Self.prime[bit / 64] &- (bit < 64 ? 2 : 0)
            if word >> UInt64(bit % 64) & 1 == 1 { result = result * self }
        }
        return result
    }
}

private extension UInt64 {
    @inline(__always)
    static func sum(_ left: UInt64, _ right: UInt64, _ carry: inout UInt64) -> UInt64 {
        let (part, first) = left.addingReportingOverflow(right), (result, second) = part.addingReportingOverflow(carry)
        carry = (first ? 1 : 0) | (second ? 1 : 0)
        return result
    }

    @inline(__always)
    static func difference(_ left: UInt64, _ right: UInt64, _ borrow: inout UInt64) -> UInt64 {
        let (part, first) = left.subtractingReportingOverflow(right), (result, second) = part.subtractingReportingOverflow(borrow)
        borrow = (first ? 1 : 0) | (second ? 1 : 0)
        return result
    }

    @inline(__always)
    static func product(_ left: UInt64, _ right: UInt64, plus term: UInt64, _ carry: inout UInt64) -> UInt64 {
        var (high, low) = left.multipliedFullWidth(by: right), over = false
        (low, over) = low.addingReportingOverflow(term)
        if over { high &+= 1 }
        (low, over) = low.addingReportingOverflow(carry)
        if over { high &+= 1 }
        carry = high
        return low
    }
}

struct P256Field: CurveField {
    static let prime: [UInt64] = [.max, 0xffff_ffff, 0, 0xffff_ffff_0000_0001]
    static let zero = P256Field(0, 0, 0, 0)
    static let one = P256Field(1, 0xffff_ffff_0000_0000, .max, 0xffff_fffe)
    private static let squaredRadix = P256Field(3, 0xffff_fffb_ffff_ffff, 0xffff_ffff_ffff_fffe, 0x4_ffff_fffd)

    private let limb0, limb1, limb2, limb3: UInt64

    private init(_ limb0: UInt64, _ limb1: UInt64, _ limb2: UInt64, _ limb3: UInt64) {
        (self.limb0, self.limb1, self.limb2, self.limb3) = (limb0, limb1, limb2, limb3)
    }

    @inline(__always)
    private init(reducing limb0: UInt64, _ limb1: UInt64, _ limb2: UInt64, _ limb3: UInt64, carry: UInt64) {
        guard carry != 0 || limb3 > 0xffff_ffff_0000_0000 else {
            self.init(limb0, limb1, limb2, limb3)
            return
        }
        var borrow: UInt64 = 0
        let first = UInt64.difference(limb0, .max, &borrow), second = UInt64.difference(limb1, 0xffff_ffff, &borrow)
        let third = UInt64.difference(limb2, 0, &borrow), fourth = UInt64.difference(limb3, 0xffff_ffff_0000_0001, &borrow)
        self = borrow > carry ? P256Field(limb0, limb1, limb2, limb3) : P256Field(first, second, third, fourth)
    }

    init(_ words: [UInt64]) { self = P256Field(words[0], words[1], words[2], words[3]) * Self.squaredRadix }

    static func + (left: P256Field, right: P256Field) -> P256Field {
        var carry: UInt64 = 0
        let first = UInt64.sum(left.limb0, right.limb0, &carry), second = UInt64.sum(left.limb1, right.limb1, &carry)
        let third = UInt64.sum(left.limb2, right.limb2, &carry), fourth = UInt64.sum(left.limb3, right.limb3, &carry)
        return P256Field(reducing: first, second, third, fourth, carry: carry)
    }

    static func - (left: P256Field, right: P256Field) -> P256Field {
        var borrow: UInt64 = 0, carry: UInt64 = 0
        let first = UInt64.difference(left.limb0, right.limb0, &borrow), second = UInt64.difference(left.limb1, right.limb1, &borrow)
        let third = UInt64.difference(left.limb2, right.limb2, &borrow), fourth = UInt64.difference(left.limb3, right.limb3, &borrow)
        guard borrow != 0 else { return P256Field(first, second, third, fourth) }
        return P256Field(UInt64.sum(first, .max, &carry), UInt64.sum(second, 0xffff_ffff, &carry),
                         UInt64.sum(third, 0, &carry), UInt64.sum(fourth, 0xffff_ffff_0000_0001, &carry))
    }

    static func * (left: P256Field, right: P256Field) -> P256Field {
        var total = Total()
        total.add(left, times: right.limb0)
        total.add(left, times: right.limb1)
        total.add(left, times: right.limb2)
        total.add(left, times: right.limb3)
        return P256Field(reducing: total.limb0, total.limb1, total.limb2, total.limb3, carry: total.top)
    }

    var squared: P256Field {
        var high: UInt64 = 0, carry: UInt64 = 0
        let part1 = UInt64.product(limb0, limb1, plus: 0, &high), part2 = UInt64.product(limb0, limb2, plus: 0, &high)
        var part3 = UInt64.product(limb0, limb3, plus: 0, &high), part4 = high
        high = 0
        part3 = .product(limb1, limb2, plus: part3, &high)
        part4 = .product(limb1, limb3, plus: part4, &high)
        let part5 = UInt64.product(limb2, limb3, plus: 0, &high), part6 = high
        let square0 = limb0.multipliedFullWidth(by: limb0), square1 = limb1.multipliedFullWidth(by: limb1)
        let square2 = limb2.multipliedFullWidth(by: limb2), square3 = limb3.multipliedFullWidth(by: limb3)
        var total = Total(limb0: square0.low, limb1: .sum(part1 << 1, square0.high, &carry),
                          limb2: .sum(part2 << 1 | part1 >> 63, square1.low, &carry), limb3: .sum(part3 << 1 | part2 >> 63, square1.high, &carry))
        let word4 = UInt64.sum(part4 << 1 | part3 >> 63, square2.low, &carry), word5 = UInt64.sum(part5 << 1 | part4 >> 63, square2.high, &carry)
        let word6 = UInt64.sum(part6 << 1 | part5 >> 63, square3.low, &carry), word7 = part6 >> 63 &+ square3.high &+ carry
        for _ in 0..<4 { total.fold(total.top, 0) }
        carry = 0
        let first = UInt64.sum(total.limb0, word4, &carry), second = UInt64.sum(total.limb1, word5, &carry)
        let third = UInt64.sum(total.limb2, word6, &carry), fourth = UInt64.sum(total.limb3, word7, &carry)
        return P256Field(reducing: first, second, third, fourth, carry: carry &+ total.top)
    }

    private struct Total {
        var limb0: UInt64 = 0, limb1: UInt64 = 0, limb2: UInt64 = 0, limb3: UInt64 = 0, top: UInt64 = 0

        @inline(__always)
        mutating func add(_ value: P256Field, times factor: UInt64) {
            var high: UInt64 = 0, over: UInt64 = 0
            limb0 = .product(value.limb0, factor, plus: limb0, &high)
            limb1 = .product(value.limb1, factor, plus: limb1, &high)
            limb2 = .product(value.limb2, factor, plus: limb2, &high)
            limb3 = .product(value.limb3, factor, plus: limb3, &high)
            let last = UInt64.sum(high, top, &over)
            fold(last, over)
        }

        @inline(__always)
        mutating func fold(_ last: UInt64, _ over: UInt64) {
            let low = limb0, part = low.multipliedFullWidth(by: 0xffff_ffff_0000_0001)
            var carry: UInt64 = 0
            limb0 = .sum(limb1, low << 32, &carry)
            limb1 = .sum(limb2, low >> 32, &carry)
            limb2 = .sum(limb3, part.low, &carry)
            limb3 = .sum(last, part.high, &carry)
            top = over &+ carry
        }
    }
}

struct P384Field: CurveField {
    static let prime: [UInt64] = [0xffff_ffff, 0xffff_ffff_0000_0000, 0xffff_ffff_ffff_fffe, .max, .max, .max]
    static let zero = P384Field(0, 0, 0, 0, 0, 0)
    static let one = P384Field(0xffff_ffff_0000_0001, 0xffff_ffff, 1, 0, 0, 0)
    private static let squaredRadix = P384Field(0xffff_fffe_0000_0001, 0x2_0000_0000, 0xffff_fffe_0000_0000, 0x2_0000_0000, 1, 0)

    private let limb0, limb1, limb2, limb3, limb4, limb5: UInt64

    private init(_ limb0: UInt64, _ limb1: UInt64, _ limb2: UInt64, _ limb3: UInt64, _ limb4: UInt64, _ limb5: UInt64) {
        (self.limb0, self.limb1, self.limb2, self.limb3, self.limb4, self.limb5) = (limb0, limb1, limb2, limb3, limb4, limb5)
    }

    @inline(__always)
    private func reduced(_ carry: UInt64) -> P384Field {
        guard carry != 0 || limb3 & limb4 & limb5 == .max else { return self }
        var over: UInt64 = 0
        let first = UInt64.sum(limb0, 0xffff_ffff_0000_0001, &over), second = UInt64.sum(limb1, 0xffff_ffff, &over), third = UInt64.sum(limb2, 1, &over)
        let fourth = UInt64.sum(limb3, 0, &over), fifth = UInt64.sum(limb4, 0, &over), sixth = UInt64.sum(limb5, 0, &over)
        return over | carry != 0 ? P384Field(first, second, third, fourth, fifth, sixth) : self
    }

    init(_ words: [UInt64]) { self = P384Field(words[0], words[1], words[2], words[3], words[4], words[5]) * Self.squaredRadix }

    static func + (left: P384Field, right: P384Field) -> P384Field {
        var carry: UInt64 = 0
        let first = UInt64.sum(left.limb0, right.limb0, &carry), second = UInt64.sum(left.limb1, right.limb1, &carry)
        let third = UInt64.sum(left.limb2, right.limb2, &carry), fourth = UInt64.sum(left.limb3, right.limb3, &carry)
        let fifth = UInt64.sum(left.limb4, right.limb4, &carry), sixth = UInt64.sum(left.limb5, right.limb5, &carry)
        return P384Field(first, second, third, fourth, fifth, sixth).reduced(carry)
    }

    static func - (left: P384Field, right: P384Field) -> P384Field {
        var borrow: UInt64 = 0
        let first = UInt64.difference(left.limb0, right.limb0, &borrow), second = UInt64.difference(left.limb1, right.limb1, &borrow)
        let third = UInt64.difference(left.limb2, right.limb2, &borrow), fourth = UInt64.difference(left.limb3, right.limb3, &borrow)
        let fifth = UInt64.difference(left.limb4, right.limb4, &borrow), sixth = UInt64.difference(left.limb5, right.limb5, &borrow)
        guard borrow != 0 else { return P384Field(first, second, third, fourth, fifth, sixth) }
        borrow = 0
        return P384Field(UInt64.difference(first, 0xffff_ffff_0000_0001, &borrow), UInt64.difference(second, 0xffff_ffff, &borrow),
                         UInt64.difference(third, 1, &borrow), UInt64.difference(fourth, 0, &borrow),
                         UInt64.difference(fifth, 0, &borrow), UInt64.difference(sixth, 0, &borrow))
    }

    static func * (left: P384Field, right: P384Field) -> P384Field {
        var total = Total()
        total.add(left, times: right.limb0)
        total.add(left, times: right.limb1)
        total.add(left, times: right.limb2)
        total.add(left, times: right.limb3)
        total.add(left, times: right.limb4)
        total.add(left, times: right.limb5)
        return P384Field(total.limb0, total.limb1, total.limb2, total.limb3, total.limb4, total.limb5).reduced(total.top)
    }

    var squared: P384Field {
        var high: UInt64 = 0, carry: UInt64 = 0
        let part1 = UInt64.product(limb0, limb1, plus: 0, &high), part2 = UInt64.product(limb0, limb2, plus: 0, &high)
        var part3 = UInt64.product(limb0, limb3, plus: 0, &high), part4 = UInt64.product(limb0, limb4, plus: 0, &high)
        var part5 = UInt64.product(limb0, limb5, plus: 0, &high), part6 = high
        high = 0
        part3 = .product(limb1, limb2, plus: part3, &high)
        part4 = .product(limb1, limb3, plus: part4, &high)
        part5 = .product(limb1, limb4, plus: part5, &high)
        part6 = .product(limb1, limb5, plus: part6, &high)
        var part7 = high
        high = 0
        part5 = .product(limb2, limb3, plus: part5, &high)
        part6 = .product(limb2, limb4, plus: part6, &high)
        part7 = .product(limb2, limb5, plus: part7, &high)
        var part8 = high
        high = 0
        part7 = .product(limb3, limb4, plus: part7, &high)
        part8 = .product(limb3, limb5, plus: part8, &high)
        let part9 = UInt64.product(limb4, limb5, plus: 0, &high), part10 = high
        let square0 = limb0.multipliedFullWidth(by: limb0), square1 = limb1.multipliedFullWidth(by: limb1), square2 = limb2.multipliedFullWidth(by: limb2)
        let square3 = limb3.multipliedFullWidth(by: limb3), square4 = limb4.multipliedFullWidth(by: limb4), square5 = limb5.multipliedFullWidth(by: limb5)
        var total = Total()
        total.limb0 = square0.low
        total.limb1 = .sum(part1 << 1, square0.high, &carry)
        total.limb2 = .sum(part2 << 1 | part1 >> 63, square1.low, &carry)
        total.limb3 = .sum(part3 << 1 | part2 >> 63, square1.high, &carry)
        total.limb4 = .sum(part4 << 1 | part3 >> 63, square2.low, &carry)
        total.limb5 = .sum(part5 << 1 | part4 >> 63, square2.high, &carry)
        let word6 = UInt64.sum(part6 << 1 | part5 >> 63, square3.low, &carry), word7 = UInt64.sum(part7 << 1 | part6 >> 63, square3.high, &carry)
        let word8 = UInt64.sum(part8 << 1 | part7 >> 63, square4.low, &carry), word9 = UInt64.sum(part9 << 1 | part8 >> 63, square4.high, &carry)
        let word10 = UInt64.sum(part10 << 1 | part9 >> 63, square5.low, &carry), word11 = part10 >> 63 &+ square5.high &+ carry
        for _ in 0..<6 { total.fold(total.top, 0) }
        carry = 0
        let first = UInt64.sum(total.limb0, word6, &carry), second = UInt64.sum(total.limb1, word7, &carry)
        let third = UInt64.sum(total.limb2, word8, &carry), fourth = UInt64.sum(total.limb3, word9, &carry)
        let fifth = UInt64.sum(total.limb4, word10, &carry), sixth = UInt64.sum(total.limb5, word11, &carry)
        return P384Field(first, second, third, fourth, fifth, sixth).reduced(carry &+ total.top)
    }

    private struct Total {
        var limb0: UInt64 = 0, limb1: UInt64 = 0, limb2: UInt64 = 0, limb3: UInt64 = 0, limb4: UInt64 = 0, limb5: UInt64 = 0, top: UInt64 = 0

        @inline(__always)
        mutating func add(_ value: P384Field, times factor: UInt64) {
            var high: UInt64 = 0, over: UInt64 = 0
            limb0 = .product(value.limb0, factor, plus: limb0, &high)
            limb1 = .product(value.limb1, factor, plus: limb1, &high)
            limb2 = .product(value.limb2, factor, plus: limb2, &high)
            limb3 = .product(value.limb3, factor, plus: limb3, &high)
            limb4 = .product(value.limb4, factor, plus: limb4, &high)
            limb5 = .product(value.limb5, factor, plus: limb5, &high)
            let last = UInt64.sum(high, top, &over)
            fold(last, over)
        }

        @inline(__always)
        mutating func fold(_ last: UInt64, _ over: UInt64) {
            let fold = limb0 &+ limb0 << 32
            var carry = fold.multipliedFullWidth(by: 0xffff_ffff_0000_0001).high, more: UInt64 = 0, borrow: UInt64 = 0
            let second = UInt64.product(fold, 0xffff_ffff, plus: 0, &carry), third = UInt64.sum(carry, fold, &more)
            limb0 = .difference(limb1, second, &borrow)
            limb1 = .difference(limb2, third, &borrow)
            limb2 = .difference(limb3, more, &borrow)
            limb3 = .difference(limb4, 0, &borrow)
            limb4 = .difference(limb5, 0, &borrow)
            var extra: UInt64 = 0
            limb5 = .difference(.sum(last, fold, &extra), 0, &borrow)
            top = over &+ extra &- borrow
        }
    }
}

struct P521Field: CurveField {
    static let prime: [UInt64] = [UInt64](repeating: .max, count: 8) + [0x1ff]
    static let zero = P521Field([0, 0, 0, 0, 0, 0, 0, 0, 0])
    static let one = P521Field([1, 0, 0, 0, 0, 0, 0, 0, 0])

    private static let mask: UInt64 = 1 << 58 - 1
    private let limb0, limb1, limb2, limb3, limb4, limb5, limb6, limb7, limb8: UInt64

    private init(_ limb0: UInt64, _ limb1: UInt64, _ limb2: UInt64, _ limb3: UInt64, _ limb4: UInt64,
                 _ limb5: UInt64, _ limb6: UInt64, _ limb7: UInt64, _ limb8: UInt64) {
        (self.limb0, self.limb1, self.limb2, self.limb3) = (limb0, limb1, limb2, limb3)
        (self.limb4, self.limb5, self.limb6, self.limb7, self.limb8) = (limb4, limb5, limb6, limb7, limb8)
    }

    private init(carrying limb0: UInt64, _ limb1: UInt64, _ limb2: UInt64, _ limb3: UInt64, _ limb4: UInt64,
                 _ limb5: UInt64, _ limb6: UInt64, _ limb7: UInt64, _ limb8: UInt64) {
        let mask = Self.mask
        self.limb0 = limb0 & mask &+ (limb8 >> 58) << 1
        self.limb1 = limb1 & mask &+ limb0 >> 58
        self.limb2 = limb2 & mask &+ limb1 >> 58
        self.limb3 = limb3 & mask &+ limb2 >> 58
        self.limb4 = limb4 & mask &+ limb3 >> 58
        self.limb5 = limb5 & mask &+ limb4 >> 58
        self.limb6 = limb6 & mask &+ limb5 >> 58
        self.limb7 = limb7 & mask &+ limb6 >> 58
        self.limb8 = limb8 & mask &+ limb7 >> 58
    }

    init(_ words: [UInt64]) {
        func limb(_ index: Int) -> UInt64 {
            let bit = index * 58, word = bit / 64, shift = UInt64(bit % 64)
            return (words[word] >> shift | (shift > 6 && word < 8 ? words[word + 1] << (64 - shift) : 0)) & Self.mask
        }
        self.init(carrying: limb(0), limb(1), limb(2), limb(3), limb(4), limb(5), limb(6), limb(7), limb(8))
    }

    private func carried(adding extra: UInt64) -> (value: P521Field, top: UInt64) {
        let mask = Self.mask, first = limb0 &+ extra, second = limb1 &+ first >> 58, third = limb2 &+ second >> 58, fourth = limb3 &+ third >> 58
        let fifth = limb4 &+ fourth >> 58, sixth = limb5 &+ fifth >> 58, seventh = limb6 &+ sixth >> 58, eighth = limb7 &+ seventh >> 58
        let ninth = limb8 &+ eighth >> 58
        return (P521Field(first & mask, second & mask, third & mask, fourth & mask, fifth & mask, sixth & mask, seventh & mask, eighth & mask,
                          ninth & mask >> 1), ninth >> 57)
    }

    private var isZero: Bool {
        let (part, top) = carried(adding: 0), (whole, last) = part.carried(adding: top)
        let any = whole.limb0 &+ last | whole.limb1 | whole.limb2 | whole.limb3 | whole.limb4 | whole.limb5 | whole.limb6 | whole.limb7 | whole.limb8
        let all = whole.limb0 & whole.limb1 & whole.limb2 & whole.limb3 & whole.limb4 & whole.limb5 & whole.limb6 & whole.limb7
        return any == 0 || last == 0 && all == Self.mask && whole.limb8 == Self.mask >> 1
    }

    static func == (left: P521Field, right: P521Field) -> Bool { (left - right).isZero }

    static func + (left: P521Field, right: P521Field) -> P521Field {
        P521Field(carrying: left.limb0 &+ right.limb0, left.limb1 &+ right.limb1, left.limb2 &+ right.limb2,
                  left.limb3 &+ right.limb3, left.limb4 &+ right.limb4, left.limb5 &+ right.limb5,
                  left.limb6 &+ right.limb6, left.limb7 &+ right.limb7, left.limb8 &+ right.limb8)
    }

    static func - (left: P521Field, right: P521Field) -> P521Field {
        let four = mask * 4, last = mask >> 1 * 4
        return P521Field(carrying: left.limb0 &+ four &- right.limb0, left.limb1 &+ four &- right.limb1, left.limb2 &+ four &- right.limb2,
                         left.limb3 &+ four &- right.limb3, left.limb4 &+ four &- right.limb4, left.limb5 &+ four &- right.limb5,
                         left.limb6 &+ four &- right.limb6, left.limb7 &+ four &- right.limb7, left.limb8 &+ last &- right.limb8)
    }

    private init(folding carry: UInt64, _ first: UInt64, _ second: UInt64, _ third: UInt64, _ fourth: UInt64,
                 _ fifth: UInt64, _ sixth: UInt64, _ seventh: UInt64, _ eighth: UInt64, _ ninth: UInt64) {
        let first = first &+ (carry & Self.mask >> 1) << 1
        (limb0, limb1, limb2) = (first & Self.mask, second &+ first >> 58 &+ carry >> 57, third)
        (limb3, limb4, limb5, limb6, limb7, limb8) = (fourth, fifth, sixth, seventh, eighth, ninth)
    }

    static func * (left: P521Field, right: P521Field) -> P521Field {
        let (r0, r1, r2, r3, r4, r5) = (right.limb0, right.limb1, right.limb2, right.limb3, right.limb4, right.limb5)
        let (r6, r7, r8) = (right.limb6, right.limb7, right.limb8)
        let (w1, w2, w3, w4, w5, w6, w7, w8) = (r1 << 1, r2 << 1, r3 << 1, r4 << 1, r5 << 1, r6 << 1, r7 << 1, r8 << 1)
        let first = left.column(r0, w8, w7, w6, w5, w4, w3, w2, w1, carry: 0)
        let second = left.column(r1, r0, w8, w7, w6, w5, w4, w3, w2, carry: first.carry)
        let third = left.column(r2, r1, r0, w8, w7, w6, w5, w4, w3, carry: second.carry)
        let fourth = left.column(r3, r2, r1, r0, w8, w7, w6, w5, w4, carry: third.carry)
        let fifth = left.column(r4, r3, r2, r1, r0, w8, w7, w6, w5, carry: fourth.carry)
        let sixth = left.column(r5, r4, r3, r2, r1, r0, w8, w7, w6, carry: fifth.carry)
        let seventh = left.column(r6, r5, r4, r3, r2, r1, r0, w8, w7, carry: sixth.carry)
        let eighth = left.column(r7, r6, r5, r4, r3, r2, r1, r0, w8, carry: seventh.carry)
        let ninth = left.column(r8, r7, r6, r5, r4, r3, r2, r1, r0, carry: eighth.carry)
        return P521Field(folding: ninth.carry, first.limb, second.limb, third.limb, fourth.limb, fifth.limb,
                         sixth.limb, seventh.limb, eighth.limb, ninth.limb)
    }

    @inline(__always)
    private func column(_ a: UInt64, _ b: UInt64, _ c: UInt64, _ d: UInt64, _ e: UInt64, _ f: UInt64, _ g: UInt64, _ h: UInt64, _ i: UInt64,
                        carry: UInt64) -> WideSum {
        var sum = WideSum(low: carry)
        sum.add(limb0, a); sum.add(limb1, b); sum.add(limb2, c)
        sum.add(limb3, d); sum.add(limb4, e); sum.add(limb5, f)
        sum.add(limb6, g); sum.add(limb7, h); sum.add(limb8, i)
        return sum
    }

    var squared: P521Field {
        let (a0, a1, a2, a3, a4, a5, a6, a7, a8) = (limb0, limb1, limb2, limb3, limb4, limb5, limb6, limb7, limb8)
        let (d0, d1, d2, d3) = (a0 << 1, a1 << 1, a2 << 1, a3 << 1), (d5, d6, d7, d8) = (a5 << 1, a6 << 1, a7 << 1, a8 << 1)
        let (q5, q6, q7, q8) = (a5 << 2, a6 << 2, a7 << 2, a8 << 2)
        let first = WideSum.of((a0, a0), (a1, q8), (a2, q7), (a3, q6), (a4, q5), carry: 0)
        let second = WideSum.of((d0, a1), (a2, q8), (a3, q7), (a4, q6), (a5, d5), carry: first.carry)
        let third = WideSum.of((d0, a2), (a1, a1), (a3, q8), (a4, q7), (a5, q6), carry: second.carry)
        let fourth = WideSum.of((d0, a3), (d1, a2), (a4, q8), (a5, q7), (a6, d6), carry: third.carry)
        let fifth = WideSum.of((d0, a4), (d1, a3), (a2, a2), (a5, q8), (a6, q7), carry: fourth.carry)
        let sixth = WideSum.of((d0, a5), (d1, a4), (d2, a3), (a6, q8), (a7, d7), carry: fifth.carry)
        let seventh = WideSum.of((d0, a6), (d1, a5), (d2, a4), (a3, a3), (a7, q8), carry: sixth.carry)
        let eighth = WideSum.of((d0, a7), (d1, a6), (d2, a5), (d3, a4), (a8, d8), carry: seventh.carry)
        let ninth = WideSum.of((d0, a8), (d1, a7), (d2, a6), (d3, a5), (a4, a4), carry: eighth.carry)
        return P521Field(folding: ninth.carry, first.limb, second.limb, third.limb, fourth.limb, fifth.limb,
                         sixth.limb, seventh.limb, eighth.limb, ninth.limb)
    }

    private struct WideSum {
        var high: UInt64 = 0
        var low: UInt64
        var limb: UInt64 { low & P521Field.mask }
        var carry: UInt64 { high << 6 | low >> 58 }

        @inline(__always)
        mutating func add(_ left: UInt64, _ right: UInt64) {
            let product = left.multipliedFullWidth(by: right)
            let (sum, overflow) = low.addingReportingOverflow(product.low)
            low = sum
            high = high &+ product.high &+ (overflow ? 1 : 0)
        }

        @inline(__always)
        static func of(_ a: (UInt64, UInt64), _ b: (UInt64, UInt64), _ c: (UInt64, UInt64), _ d: (UInt64, UInt64), _ e: (UInt64, UInt64), carry: UInt64) -> WideSum {
            var sum = WideSum(low: carry)
            sum.add(a.0, a.1); sum.add(b.0, b.1); sum.add(c.0, c.1); sum.add(d.0, d.1); sum.add(e.0, e.1)
            return sum
        }
    }
}
