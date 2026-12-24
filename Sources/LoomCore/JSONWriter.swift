import Foundation

struct LoomJSONBudget {
    private var nodes: Int
    private var remaining: Int
    private var seen: Set<ObjectIdentifier> = []
    private(set) var shapes: [LoomShape] = []
    private(set) var slack = 0

    init(bytes: Int, nodes: Int) {
        remaining = bytes
        self.nodes = nodes
    }

    mutating func admits(_ value: Value, depth: Int) -> Bool {
        guard depth >= 0, nodes > 0, remaining > 0 else { return false }
        nodes -= 1
        remaining -= 1
        switch value {
        case .null, .bool, .int: return true
        case let .double(value):
            #if canImport(Darwin)
            if value != value.rounded(.towardZero) { slack += 24 }
            #endif
            return value.isFinite
        case let .string(value):
            remaining -= value.utf8.count
            return remaining >= 0
        case let .list(items):
            guard depth > 0, items.count <= nodes else { return false }
            for item in items {
                guard admits(item, depth: depth - 1) else { return false }
            }
            return true
        case let .record(record):
            guard depth > 0, record.count <= nodes else { return false }
            if record.shape !== shapes.last, seen.insert(ObjectIdentifier(record.shape)).inserted { shapes.append(record.shape) }
            for (key, item) in record {
                remaining -= key.utf8.count
                guard admits(item, depth: depth - 1) else { return false }
            }
            return true
        case .spans: return false
        }
    }
}

struct LoomJSONWriter {
    private static let null = Array("null".utf8)
    private static let yes = Array("true".utf8)
    private static let no = Array("false".utf8)
    private static let hex = Array("0123456789abcdef".utf8)

    private(set) var bytes: [UInt8] = []
    private(set) var needsFoundation = false
    private let limit: Int
    private let orders: [ObjectIdentifier: LoomJSONKeyOrder]
    private var recent: LoomJSONKeyOrder?

    init(limit: Int = .max, orders: [ObjectIdentifier: LoomJSONKeyOrder] = [:]) {
        self.limit = limit
        self.orders = orders
    }

    mutating func write(_ value: Value) -> Bool {
        switch value {
        case .null: bytes += Self.null
        case let .bool(flag): bytes += flag ? Self.yes : Self.no
        case let .int(number): write(number)
        case let .double(number): write(number)
        case let .string(text): write(text)
        case let .list(items):
            var mark = UInt8(ascii: "[")
            for item in items {
                bytes.append(mark)
                mark = UInt8(ascii: ",")
                guard write(item) else { return false }
            }
            if items.isEmpty { bytes.append(mark) }
            bytes.append(UInt8(ascii: "]"))
        case let .record(record):
            if recent?.shape !== record.shape { recent = orders[ObjectIdentifier(record.shape)] }
            guard let order = recent else { return false }
            for place in order.places.indices {
                bytes += order.text[order.starts[place]..<order.starts[place + 1]]
                guard write(record.values[order.places[place]]) else { return false }
            }
            if record.isEmpty { bytes.append(UInt8(ascii: "{")) }
            bytes.append(UInt8(ascii: "}"))
        case .spans: return false
        }
        return bytes.count <= limit && !needsFoundation
    }

    private mutating func write(_ number: Int) {
        if number < 0 { bytes.append(UInt8(ascii: "-")) }
        var rest = number.magnitude
        var size = 1
        var bound: UInt = 10
        while rest >= bound {
            size += 1
            bound *= 10
        }
        bytes.append(contentsOf: repeatElement(UInt8(ascii: "0"), count: size))
        var at = bytes.count
        while rest > 0 {
            at -= 1
            bytes[at] += UInt8(truncatingIfNeeded: rest % 10)
            rest /= 10
        }
    }

    private mutating func write(_ number: Double) {
        if number.magnitude < 9_007_199_254_740_992 {
            if number == number.rounded(.towardZero), number != 0 || number.sign == .plus { return write(Int(number)) }
        } else {
            #if canImport(Darwin)
            needsFoundation = true
            #endif
        }
        bytes += number.description.utf8
        if bytes.last == UInt8(ascii: "0"), bytes[bytes.count - 2] == UInt8(ascii: ".") { bytes.removeLast(2) }
    }

    mutating func write(_ text: String) {
        bytes.append(UInt8(ascii: "\""))
        let start = bytes.count
        bytes += text.utf8
        var at = start
        while at < bytes.count, !Self.isSpecial(bytes[at]) { at += 1 }
        if at < bytes.count {
            let rest = Array(bytes[at...])
            bytes.removeSubrange(at...)
            escape(rest)
        }
        bytes.append(UInt8(ascii: "\""))
    }

    private static func isSpecial(_ byte: UInt8) -> Bool {
        #if canImport(Darwin)
        if byte == 0x7f || byte == 0xc2 || byte == 0xe2 || byte == 0xef { return true }
        #endif
        return byte < 0x20 || byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "/") || byte == UInt8(ascii: "\\")
    }

    private mutating func escape(_ text: [UInt8]) {
        var copied = 0
        for at in text.indices where Self.isSpecial(text[at]) {
            let byte = text[at]
            #if canImport(Darwin)
            switch byte {
            case 0..<9, 11, 12, 14..<0x20, 0x7f: needsFoundation = true
            case 0xc2:
                if text[at + 1] < 0xa0 { needsFoundation = true }
                continue
            case 0xe2:
                if text[at + 1] == 0x80, text[at + 2] == 0xa8 || text[at + 2] == 0xa9 { needsFoundation = true }
                continue
            case 0xef:
                if text[at + 1] == 0xbf, text[at + 2] == 0xbd { needsFoundation = true }
                continue
            default: break
            }
            #endif
            bytes += text[copied..<at]
            copied = at + 1
            bytes.append(UInt8(ascii: "\\"))
            switch byte {
            case 8: bytes.append(UInt8(ascii: "b"))
            case 9: bytes.append(UInt8(ascii: "t"))
            case 10: bytes.append(UInt8(ascii: "n"))
            case 12: bytes.append(UInt8(ascii: "f"))
            case 13: bytes.append(UInt8(ascii: "r"))
            case 0..<0x20:
                bytes += "u00".utf8
                bytes.append(Self.hex[Int(byte >> 4)])
                bytes.append(Self.hex[Int(byte & 15)])
            default: bytes.append(byte)
            }
        }
        bytes += text[copied...]
    }
}

final class LoomJSONKeyOrder {
    let shape: LoomShape
    let places: [Int]
    let starts: [Int]
    let text: [UInt8]

    private static let lock = NSLock()
    private static var known: [ObjectIdentifier: LoomJSONKeyOrder] = [:]
    private static var knownBytes = 0
    private static let knownLimit = 1 << 18
    private static let newLimit = 1_000

    static func of(_ shapes: [LoomShape]) -> [ObjectIdentifier: LoomJSONKeyOrder]? {
        var orders: [ObjectIdentifier: LoomJSONKeyOrder] = [:]
        orders.reserveCapacity(shapes.count)
        lock.lock()
        for shape in shapes { orders[ObjectIdentifier(shape)] = known[ObjectIdentifier(shape)] }
        lock.unlock()
        var missing: [LoomShape] = []
        for shape in shapes where orders[ObjectIdentifier(shape)] == nil {
            if shape.count > 1 {
                missing.append(shape)
            } else if let order = LoomJSONKeyOrder(shape) {
                orders[ObjectIdentifier(shape)] = order
            } else {
                return nil
            }
        }
        if missing.isEmpty { return orders }
        guard missing.count <= newLimit, let made = make(missing) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        for order in made {
            orders[ObjectIdentifier(order.shape)] = order
            let size = order.text.count + 16 * order.places.count + 64
            guard order.shape.id != .max, size <= knownLimit else { continue }
            if knownBytes + size > knownLimit {
                known.removeAll(keepingCapacity: true)
                knownBytes = 0
            }
            if known.updateValue(order, forKey: ObjectIdentifier(order.shape)) == nil { knownBytes += size }
        }
        return orders
    }

    private static func make(_ shapes: [LoomShape]) -> [LoomJSONKeyOrder]? {
        var records: [[String: Int]] = []
        records.reserveCapacity(shapes.count)
        for shape in shapes {
            var places: [String: Int] = [:]
            places.reserveCapacity(shape.count)
            for (place, key) in shape.keys.enumerated() { places[key] = place }
            guard places.count == shape.count else { return nil }
            records.append(places)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: records, options: [.sortedKeys]) else { return nil }
        let bytes = [UInt8](data)
        var at = 1
        var orders: [LoomJSONKeyOrder] = []
        orders.reserveCapacity(shapes.count)
        for shape in shapes {
            guard let order = LoomJSONKeyOrder(shape, bytes, &at) else { return nil }
            orders.append(order)
        }
        return orders
    }

    private init?(_ shape: LoomShape) {
        var writer = LoomJSONWriter()
        if let key = shape.keys.first { writer.write(key) }
        guard !writer.needsFoundation else { return nil }
        self.shape = shape
        places = Array(shape.keys.indices)
        text = shape.keys.isEmpty ? [] : [UInt8(ascii: "{")] + writer.bytes + [UInt8(ascii: ":")]
        starts = [0, text.count]
    }

    private init?(_ shape: LoomShape, _ bytes: [UInt8], _ at: inout Int) {
        var places: [Int] = []
        var starts = [0]
        var text: [UInt8] = []
        places.reserveCapacity(shape.count)
        starts.reserveCapacity(shape.count + 1)
        while places.count < shape.count {
            let start = at
            at += 2
            while at < bytes.count, bytes[at] != UInt8(ascii: "\"") { at += bytes[at] == UInt8(ascii: "\\") ? 2 : 1 }
            at += 1
            guard at < bytes.count, bytes[at] == UInt8(ascii: ":") else { return nil }
            text += bytes[start...at]
            starts.append(text.count)
            at += 1
            var place = 0
            while at < bytes.count, bytes[at] != UInt8(ascii: ","), bytes[at] != UInt8(ascii: "}") {
                place = place * 10 + Int(bytes[at]) - 48
                at += 1
            }
            guard at < bytes.count, shape.keys.indices.contains(place) else { return nil }
            places.append(place)
        }
        at += 2
        self.shape = shape
        self.places = places
        self.starts = starts
        self.text = text
    }
}
