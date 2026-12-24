struct SpellingFlagSets: Sendable {
    enum Kind { case byte, long, number, letter }

    static let hidden: UInt16 = .max
    static let none: UInt32 = 0
    private static let zero: UInt16 = .max - 1
    private static let largest = 65_500

    var kind = Kind.byte
    fileprivate var store: [UInt16] = []
    fileprivate var ends: [UInt32] = [0]
    private var known: [SpellingKey<UInt8>: UInt32] = [:]
    private var short: [UInt64: UInt32] = [:]
    private var made: [SpellingKey<UInt16>: UInt32] = [SpellingKey([]): 0]
    private var aliases: [UInt32] = []

    var usesAliases: Bool { !aliases.isEmpty }

    func flags(_ set: UInt32) -> ArraySlice<UInt16> {
        set == Self.none ? [] : store[Int(ends[Int(set) - 1]) ..< Int(ends[Int(set)])]
    }

    func parse(_ bytes: ArraySlice<UInt8>) -> [UInt16] {
        switch kind {
        case .byte: return bytes.map(UInt16.init)
        case .letter: return SpellingEncoding.utf8.letters(bytes)
        case .long:
            return stride(from: bytes.startIndex, to: bytes.endIndex - 1, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        case .number:
            var result: [UInt16] = [], at = bytes.startIndex
            while at < bytes.endIndex {
                let end = bytes[at...].firstIndex(of: 0x2C) ?? bytes.endIndex
                if let number = Self.number(bytes[at ..< end]), number <= Self.largest { result.append(number == 0 ? Self.zero : UInt16(number)) }
                at = end + 1
            }
            return result
        }
    }

    func flag(_ bytes: ArraySlice<UInt8>) -> UInt16 { parse(bytes).first ?? 0 }

    static func number(_ bytes: ArraySlice<UInt8>) -> Int? {
        var value = 0, seen = false
        for byte in bytes {
            guard byte >= 0x30, byte <= 0x39 else { break }
            value = value * 10 + Int(byte - 0x30)
            seen = true
            if value > 100_000_000 { return nil }
        }
        return seen ? value : nil
    }

    mutating func addAlias(_ bytes: ArraySlice<UInt8>) { aliases.append(insert(parse(bytes))) }

    mutating func set(_ source: [UInt8], _ range: Range<Int>) -> UInt32 {
        if range.isEmpty { return Self.none }
        var key: UInt64 = range.count < 8 ? 1 : 0
        if key != 0 {
            for at in range { key = key << 8 | UInt64(source[at]) }
            if let found = short[key] { return found }
        }
        let bytes = source[range]
        if key == 0, let found = known[SpellingKey(bytes)] { return found }
        let result: UInt32
        if usesAliases, let number = Self.number(bytes), bytes.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) {
            result = number > 0 && number <= aliases.count ? aliases[number - 1] : Self.none
        } else {
            result = insert(parse(bytes))
        }
        if key != 0 { short[key] = result } else { known[SpellingKey(bytes)] = result }
        return result
    }

    mutating func adding(_ flag: UInt16, to set: UInt32) -> UInt32 { insert(Array(flags(set)) + [flag]) }

    mutating func insert(_ flags: [UInt16]) -> UInt32 {
        var unique: [UInt16] = []
        for flag in flags.sorted() where flag != 0 && flag != unique.last { unique.append(flag) }
        if let found = made[SpellingKey(unique[...])] { return found }
        store += unique
        ends.append(UInt32(store.count))
        let id = UInt32(ends.count - 1)
        made[SpellingKey(unique[...])] = id
        return id
    }
}

final class SpellingFlagTable: Sendable {
    private let store: [UInt16]
    private let ends: [UInt32]
    private let masks: [UInt64]

    init(_ sets: SpellingFlagSets) {
        (store, ends) = (sets.store, sets.ends)
        masks = sets.ends.indices.map { sets.flags(UInt32($0)).reduce(0) { $0 | Self.mask($1) } }
    }

    private static func mask(_ flag: UInt16) -> UInt64 { 1 << UInt64(flag & 63) }

    func contains(_ set: UInt32, _ flag: UInt16) -> Bool {
        guard flag != 0, masks[Int(set)] & Self.mask(flag) != 0 else { return false }
        var start = Int(ends[Int(set) - 1]), end = Int(ends[Int(set)])
        while start < end {
            let middle = (start + end) / 2
            if store[middle] == flag { return true }
            if store[middle] < flag { start = middle + 1 } else { end = middle }
        }
        return false
    }

    func flags(_ set: UInt32) -> ArraySlice<UInt16> {
        set == SpellingFlagSets.none ? [] : store[Int(ends[Int(set) - 1]) ..< Int(ends[Int(set)])]
    }
}
