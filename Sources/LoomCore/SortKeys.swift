enum LoomSortKeys {
    @inline(__always)
    static func order(of keys: [Value]) -> [Int]? {
        guard keys.count >= 32, keys.count <= VM.collectionLimit else { return nil }
        switch keys[0] {
        case .double: return ordered(keys, else: numbers)
        case let .string(first): return keys.count >= 64 || isForeign(first) ? names(keys) : nil
        case .int: return keys.count >= 64 ? integers(keys) : nil
        default: return nil
        }
    }

    private static func integers(_ keys: [Value]) -> [Int]? {
        isFraction(keys[keys.count / 2]) || isFraction(keys[keys.count - 1]) ? ordered(keys, else: numbers) : nil
    }

    private static func names(_ keys: [Value]) -> [Int]? {
        isForeign(keys[0]) || isForeign(keys[keys.count / 2]) || isForeign(keys[keys.count - 1]) ? ordered(keys, else: texts) : nil
    }

    private static func ordered(_ keys: [Value], else sort: ([Value]) -> [Int]?) -> [Int]? {
        var run = 1
        while run < keys.count, !VM.precedes(keys[run], keys[run - 1], earlier: false) { run += 1 }
        if run == keys.count { return Array(keys.indices) }
        guard keys.count - run <= min(32, keys.count / 8), isOneKind(keys) else { return sort(keys) }
        var order = Array(0..<run)
        order.reserveCapacity(keys.count)
        for place in run..<keys.count {
            var low = 0, high = place
            while low < high {
                let middle = (low + high) / 2
                if VM.precedes(keys[place], keys[order[middle]], earlier: false) { high = middle } else { low = middle + 1 }
            }
            order.insert(place, at: low)
        }
        return order
    }

    private static func isOneKind(_ keys: [Value]) -> Bool {
        if case .string = keys[0] {
            for key in keys { guard case .string = key else { return false } }
            return true
        }
        for key in keys {
            switch key {
            case .int: continue
            case let .double(number) where !number.isNaN: continue
            default: return false
            }
        }
        return true
    }

    private static func isFraction(_ key: Value) -> Bool {
        if case .double = key { return true }
        return false
    }

    private static func isForeign(_ key: Value) -> Bool {
        if case let .string(text) = key { return isForeign(text) }
        return false
    }

    @inline(__always)
    private static func isForeign(_ text: String) -> Bool { text.utf8.first.map { $0 >= 0x80 } ?? false }

    private static func numbers(_ keys: [Value]) -> [Int]? {
        var ranks: [(key: Double, place: Int)] = []
        ranks.reserveCapacity(keys.count)
        for key in keys {
            switch key {
            case let .int(number) where number.magnitude <= 1 << 53: ranks.append((Double(number), ranks.count))
            case let .double(number) where !number.isNaN: ranks.append((number, ranks.count))
            default: return nil
            }
        }
        ranks.sort { $0.key != $1.key ? $0.key < $1.key : $0.place < $1.place }
        return ranks.map(\.place)
    }

    private static func texts(_ keys: [Value]) -> [Int]? {
        let limit = min(64 * keys.count, 4 << 20)
        var size = 0
        for key in keys {
            guard case let .string(text) = key else { return nil }
            size += text.utf8.count
            guard size <= limit, isComposed(text) else { return nil }
        }
        var bytes: [UInt8] = []
        var starts = [0]
        var ranks: [(prefix: UInt64, place: Int)] = []
        bytes.reserveCapacity(size)
        starts.reserveCapacity(keys.count + 1)
        ranks.reserveCapacity(keys.count)
        for key in keys {
            guard case let .string(text) = key else { return nil }
            let start = bytes.count
            bytes += text.utf8
            var prefix: UInt64 = 0
            for place in start..<start + 8 { prefix = prefix << 8 | (place < bytes.count ? UInt64(bytes[place]) : 0) }
            ranks.append((prefix, ranks.count))
            starts.append(bytes.count)
        }
        ranks.sort { a, b in
            if a.prefix != b.prefix { return a.prefix < b.prefix }
            let left = starts[a.place]..<starts[a.place + 1], right = starts[b.place]..<starts[b.place + 1]
            var step = 8
            while step < left.count, step < right.count {
                let one = bytes[left.lowerBound + step], other = bytes[right.lowerBound + step]
                if one != other { return one < other }
                step += 1
            }
            return left.count != right.count ? left.count < right.count : a.place < b.place
        }
        return ranks.map(\.place)
    }

    static func isComposed(_ text: String) -> Bool {
        var bytes = text.utf8.makeIterator()
        while let lead = bytes.next() {
            if lead < 0x80 { continue }
            guard let second = bytes.next() else { return false }
            switch lead {
            case 0xc2...0xca, 0xd0, 0xd1, 0xd3: continue
            case 0xd2: guard second >= 0x8a else { return false }
            case 0xe1: guard (0xb8...0xbb).contains(second), bytes.next() != nil else { return false }
            case 0xe2: guard let third = bytes.next(), isPlainSymbol(second, third) else { return false }
            case 0xe4...0xe9: guard bytes.next() != nil else { return false }
            case 0xef: guard second == 0xb8, bytes.next() == 0x8f else { return false }
            case 0xf0: guard let third = bytes.next(), bytes.next() != nil, second == 0x9f || (second == 0x9d && third >= 0x90) else { return false }
            default: return false
            }
        }
        return true
    }

    private static func isPlainSymbol(_ second: UInt8, _ third: UInt8) -> Bool {
        switch second {
        case 0x80: return third >= 0x82
        case 0x83: return false
        case 0x84: return third != 0xa6 && third != 0xaa && third != 0xab
        case 0x8c: return third != 0xa9 && third != 0xaa
        case 0xab: return third != 0x9c
        default: return second <= 0xaf
        }
    }
}
