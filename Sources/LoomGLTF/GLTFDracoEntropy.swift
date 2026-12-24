struct GLTFDracoReader {
    let bytes: [UInt8]
    private(set) var position: Int
    private let end: Int
    private var bit = 0

    init(_ bytes: [UInt8]) { self.init(bytes, 0..<bytes.count) }

    init(_ bytes: [UInt8], _ range: Range<Int>) {
        self.bytes = bytes
        position = range.lowerBound
        end = range.upperBound
    }

    mutating func byte() throws -> Int {
        guard position < end else { throw GLTFDraco.damaged }
        defer { position += 1 }
        return Int(bytes[position])
    }

    @inline(__always)
    mutating func number(_ size: Int) throws -> UInt32 {
        guard end - position >= size else { throw GLTFDraco.damaged }
        var value: UInt32 = 0
        for index in 0..<size { value |= UInt32(bytes[position + index]) << (8 * index) }
        position += size
        return value
    }

    mutating func float() throws -> Float {
        let value = Float(bitPattern: try number(4))
        guard value.isFinite else { throw GLTFDraco.damaged }
        return value
    }

    mutating func count() throws -> Int {
        var value = 0
        for shift in stride(from: 0, to: 35, by: 7) {
            let next = try byte()
            value |= (next & 0x7F) << shift
            if next < 0x80 {
                guard value <= Int(Int32.max) else { throw GLTFDraco.damaged }
                return value
            }
        }
        throw GLTFDraco.damaged
    }

    mutating func block(_ size: Int) throws -> Range<Int> {
        guard size <= end - position else { throw GLTFDraco.damaged }
        defer { position += size }
        return position..<position + size
    }

    mutating func bits(_ count: Int) throws -> UInt32 {
        guard count <= (end - position) * 8 - bit else { throw GLTFDraco.damaged }
        let last = bit + count
        var window: UInt64 = 0
        for index in 0..<(last + 7) / 8 { window |= UInt64(bytes[position + index]) &<< UInt64(8 * index) }
        let value = UInt32(truncatingIfNeeded: window &>> UInt64(bit) & (1 &<< UInt64(count) - 1))
        (bit, position) = (last % 8, position + last / 8)
        return value
    }

    mutating func align() {
        if bit > 0 { (bit, position) = (0, position + 1) }
    }
}

struct GLTFDracoCoder {
    private let bytes: [UInt8]
    private let start: Int
    private var offset: Int
    private var state: UInt32
    private let base: UInt32

    init(_ bytes: [UInt8], _ range: Range<Int>, base: UInt32) throws {
        guard let last = range.last else { throw GLTFDraco.damaged }
        let size = Int(bytes[last] >> 6) + 1
        guard size <= range.count else { throw GLTFDraco.damaged }
        self.bytes = bytes
        self.base = base
        start = range.lowerBound
        offset = range.upperBound - size
        var value: UInt32 = 0
        for index in 0..<size { value |= UInt32(bytes[offset + index]) << (8 * index) }
        state = value & (1 << UInt32(8 * size - 2) - 1) + base
        guard state < base * 256 else { throw GLTFDraco.damaged }
    }

    mutating func symbol(_ table: GLTFDracoSymbolTable) -> UInt32 {
        while state < base, offset > start {
            offset -= 1
            state = state << 8 | UInt32(bytes[offset])
        }
        let rest = state & (1 << table.bits - 1)
        let symbol = table.symbol(at: rest)
        let entry = table.entries[Int(symbol)]
        state = (state >> table.bits) * entry.share + rest - entry.start
        return symbol
    }

    mutating func flag(zero: Int) -> Bool {
        let share = UInt32(256 - zero)
        if state < base, offset > start {
            offset -= 1
            state = state << 8 | UInt32(bytes[offset])
        }
        let whole = (state >> 8) * share, rest = state & 255
        guard rest < share else {
            state -= whole + share
            return false
        }
        state = whole + rest
        return true
    }
}

struct GLTFDracoFlags {
    private var coder: GLTFDracoCoder
    private let zero: Int

    init(_ reader: inout GLTFDracoReader) throws {
        zero = try reader.byte()
        let size = try reader.count()
        coder = try GLTFDracoCoder(reader.bytes, reader.block(size), base: 4096)
    }

    mutating func next() -> Bool { coder.flag(zero: zero) }
}

struct GLTFDracoSymbolTable {
    struct Entry {
        let share: UInt32
        let start: UInt32
    }

    private static let largest = 1 << 18

    let bits: UInt32
    private(set) var entries: [Entry] = []
    private var used: [UInt32] = []
    private var symbols: [UInt32] = []

    init(_ reader: inout GLTFDracoReader, bits: UInt32, reads: Int) throws {
        self.bits = bits
        let total = 1 << Int(bits), count = try reader.count(), isDirect = reads >= total / 8
        guard (1...Self.largest).contains(count) else { throw GLTFDraco.damaged }
        var filled = 0
        while entries.count < count {
            let first = try reader.byte()
            if first & 3 == 3 {
                let zeros = first >> 2 + 1
                guard zeros <= count - entries.count else { throw GLTFDraco.damaged }
                entries += repeatElement(Entry(share: 0, start: 0), count: zeros)
                continue
            }
            var share = first >> 2
            for index in 0..<first & 3 { share |= try reader.byte() << (8 * index + 6) }
            guard share <= total - filled else { throw GLTFDraco.damaged }
            let symbol = UInt32(entries.count)
            entries.append(Entry(share: UInt32(share), start: UInt32(filled)))
            if isDirect {
                symbols += repeatElement(symbol, count: share)
            } else if share > 0 {
                used.append(symbol)
            }
            filled += share
        }
        guard filled == total else { throw GLTFDraco.damaged }
    }

    @inline(__always)
    func symbol(at place: UInt32) -> UInt32 {
        guard symbols.isEmpty else { return symbols[Int(place)] }
        var low = 0, high = used.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if entries[Int(used[middle])].start <= place { low = middle } else { high = middle }
        }
        return used[low]
    }
}

extension GLTFDracoReader {
    mutating func symbols(_ count: Int, components: Int) throws -> [UInt32] {
        guard count > 0 else { return [] }
        var values = Array(repeating: UInt32(0), count: count)
        switch try byte() {
        case 0:
            let table = try GLTFDracoSymbolTable(&self, bits: 12, reads: count / components)
            var coder = try coder(base: 1 << 14)
            for start in stride(from: 0, to: count, by: components) {
                let size = Int(coder.symbol(table))
                guard size <= 32 else { throw GLTFDraco.damaged }
                for index in start..<start + components { values[index] = try bits(size) }
            }
            align()
        case 1:
            let length = try byte()
            guard (1...18).contains(length) else { throw GLTFDraco.damaged }
            let precision = UInt32(min(max(3 * length / 2, 12), 20))
            let table = try GLTFDracoSymbolTable(&self, bits: precision, reads: count)
            var coder = try coder(base: 4 << precision)
            for index in values.indices { values[index] = coder.symbol(table) }
        default:
            throw GLTFDraco.damaged
        }
        return values
    }

    private mutating func coder(base: UInt32) throws -> GLTFDracoCoder {
        let size = try count()
        return try GLTFDracoCoder(bytes, block(size), base: base)
    }
}
