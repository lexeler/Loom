import Foundation

struct LoomJSONReader {
    private enum Failure: Error { case invalid }

    private struct Layout {
        var key = 0..<0
        var names: [String] = []
        var literal: LoomRecordLiteral?
        var firstLonger: Int?
        var nextSibling: Int?
    }

    private static let powers: [Double] = [
        1, 10, 100, 1_000, 10_000, 100_000, 1_000_000, 10_000_000, 100_000_000,
        1_000_000_000, 10_000_000_000, 100_000_000_000, 1_000_000_000_000,
        10_000_000_000_000, 100_000_000_000_000, 1_000_000_000_000_000,
        10_000_000_000_000_000, 100_000_000_000_000_000, 1_000_000_000_000_000_000
    ]

    private static let maxLayouts = 1024
    private static let maxLayoutWidth = 64
    private static let maxSiblings = 16

    private let bytes: [UInt8]
    private var cursor: Int
    private var nodes: Int
    private var layouts = [Layout()]
    private let uniqueKeys: Bool
    private let strict: Bool

    init(_ bytes: [UInt8], nodes: Int, uniqueKeys: Bool = false, strict: Bool = false) {
        self.bytes = bytes
        cursor = bytes.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0
        self.nodes = nodes
        self.uniqueKeys = uniqueKeys
        self.strict = strict
    }

    mutating func read(depth: Int) -> Value? {
        guard let value = try? value(depth: depth) else { return nil }
        skipWhitespace()
        return cursor == bytes.count ? value : nil
    }

    private var byte: UInt8? {
        cursor < bytes.count ? bytes[cursor] : nil
    }

    private mutating func next() { cursor += 1 }

    private mutating func take(_ expected: UInt8) -> Bool {
        guard byte == expected else { return false }
        next()
        return true
    }

    private mutating func expect(_ expected: UInt8) throws {
        guard take(expected) else { throw Failure.invalid }
    }

    private mutating func skipWhitespace() {
        while let byte, byte == 32 || byte == 10 || byte == 13 || byte == 9 { next() }
    }

    private mutating func value(depth: Int) throws -> Value {
        guard nodes > 0 else { throw Failure.invalid }
        nodes -= 1
        skipWhitespace()
        guard let byte else { throw Failure.invalid }
        switch byte {
        case 34: return .string(try string())
        case 45, 48...57: return try number()
        case 91: return .list(try array(depth: depth))
        case 123: return .record(try record(depth: depth))
        case 110: try literal("null"); return .null
        case 116: try literal("true"); return .bool(true)
        case 102: try literal("false"); return .bool(false)
        default: throw Failure.invalid
        }
    }

    private mutating func literal(_ text: String) throws {
        for byte in text.utf8 { try expect(byte) }
    }

    private mutating func beginContainer(_ depth: Int) throws {
        guard depth > 0 else { throw Failure.invalid }
        next()
        skipWhitespace()
    }

    private mutating func ended(_ close: UInt8) throws -> Bool {
        skipWhitespace()
        if take(close) { return true }
        try expect(44)
        skipWhitespace()
        return !strict && take(close)
    }

    private mutating func array(depth: Int) throws -> [Value] {
        try beginContainer(depth)
        if take(93) { return [] }
        var values: [Value] = []
        repeat {
            values.append(try value(depth: depth - 1))
        } while try !ended(93)
        return values
    }

    private mutating func record(depth: Int) throws -> LoomRecord {
        try beginContainer(depth)
        if take(125) { return LoomRecord() }
        var layout = 0
        var values: [Value] = []
        repeat {
            guard let longer = try layoutWithNextKey(after: layout) else {
                return try unusualRecord(depth: depth, names: layouts[layout].names, values: values)
            }
            let value = try member(depth: depth)
            if layouts[longer].names.count > values.count { values.append(value) }
            layout = longer
        } while try !ended(125)
        let literal = layouts[layout].literal ?? LoomRecordLiteral(layouts[layout].names)
        layouts[layout].literal = literal
        return literal.make(values, from: 0)
    }

    private mutating func layoutWithNextKey(after layout: Int) throws -> Int? {
        var previous: Int?
        var candidate = layouts[layout].firstLonger
        var siblings = 0
        while let index = candidate {
            if skipKey(layouts[index].key) { return index }
            previous = index
            candidate = layouts[index].nextSibling
            siblings += 1
        }
        guard siblings < Self.maxSiblings, layouts.count < Self.maxLayouts, layouts[layout].names.count < Self.maxLayoutWidth else { return nil }
        let start = cursor
        let name = try string()
        var longer = Layout(key: start..<cursor, names: layouts[layout].names)
        if !longer.names.contains(name) { longer.names.append(name) } else if uniqueKeys { throw Failure.invalid }
        if let previous { layouts[previous].nextSibling = layouts.count } else { layouts[layout].firstLonger = layouts.count }
        layouts.append(longer)
        return layouts.count - 1
    }

    private mutating func skipKey(_ key: Range<Int>) -> Bool {
        guard key.count <= bytes.count - cursor else { return false }
        for offset in 0..<key.count where bytes[key.lowerBound + offset] != bytes[cursor + offset] { return false }
        cursor += key.count
        return true
    }

    private mutating func member(depth: Int) throws -> Value {
        skipWhitespace()
        try expect(58)
        return try value(depth: depth - 1)
    }

    private mutating func unusualRecord(depth: Int, names: [String], values: [Value]) throws -> LoomRecord {
        var fields = Dictionary(uniqueKeysWithValues: zip(names, values))
        repeat {
            let key = try string()
            let value = try member(depth: depth)
            if fields[key] == nil { fields[key] = value } else if uniqueKeys { throw Failure.invalid }
        } while try !ended(125)
        return LoomRecord(fields)
    }

    private mutating func string() throws -> String {
        try expect(34)
        var output = ""
        while true {
            let start = cursor
            while let byte, byte >= 32, byte != 34, byte != 92 { next() }
            guard let byte, byte >= 32 else { throw Failure.invalid }
            let fragment = String(decoding: bytes[start..<cursor], as: UTF8.self)
            next()
            if byte == 34 { return output.isEmpty ? fragment : output + fragment }
            output += fragment
            output.unicodeScalars.append(try escape())
        }
    }

    private mutating func escape() throws -> Unicode.Scalar {
        guard let byte else { throw Failure.invalid }
        next()
        switch byte {
        case 34, 47, 92: return Unicode.Scalar(byte)
        case 98: return "\u{8}"
        case 102: return "\u{c}"
        case 110: return "\n"
        case 114: return "\r"
        case 116: return "\t"
        case 117:
            let first = try hexUnit()
            if (0xd800...0xdbff).contains(first) {
                try expect(92)
                try expect(117)
                let second = try hexUnit()
                guard (0xdc00...0xdfff).contains(second),
                      let scalar = Unicode.Scalar(0x10000 + ((first - 0xd800) << 10) + second - 0xdc00) else {
                    throw Failure.invalid
                }
                return scalar
            }
            guard let scalar = Unicode.Scalar(first) else { throw Failure.invalid }
            return scalar
        default:
            throw Failure.invalid
        }
    }

    private mutating func hexUnit() throws -> UInt32 {
        var result: UInt32 = 0
        for _ in 0..<4 {
            guard let byte else { throw Failure.invalid }
            let digit: UInt8
            switch byte {
            case 48...57: digit = byte - 48
            case 65...70: digit = byte - 55
            case 97...102: digit = byte - 87
            default: throw Failure.invalid
            }
            result = (result << 4) | UInt32(digit)
            next()
        }
        return result
    }

    private mutating func digits() -> Int {
        let start = cursor
        while let byte, (48...57).contains(byte) { next() }
        return cursor - start
    }

    private mutating func number() throws -> Value {
        let start = cursor
        let negative = take(45)
        let significandStart = cursor
        var whole = 0
        var magnitude: UInt64 = 0
        if take(48) {
            whole = 1
        } else {
            while let byte, (48...57).contains(byte) {
                if whole < 19 { magnitude = magnitude * 10 + UInt64(byte - 48) }
                whole += 1
                next()
            }
        }
        guard whole > 0 else { throw Failure.invalid }
        if take(46) {
            return try decimal(start: start, negative: negative, significandStart: significandStart, whole: whole, magnitude: magnitude)
        }
        if byte != 101, byte != 69, whole <= 19 {
            if negative, magnitude == UInt64(Int.max) + 1 { return .int(Int.min) }
            if let integer = Int(exactly: magnitude) { return .int(negative ? -integer : integer) }
        }
        return try finishNumber(start: start, negative: negative, significandStart: significandStart, whole: whole, fraction: 0)
    }

    @inline(never)
    private mutating func decimal(start: Int, negative: Bool, significandStart: Int, whole: Int, magnitude: UInt64) throws -> Value {
        var mantissa = magnitude
        var fraction = 0
        while let byte, (48...57).contains(byte) {
            if whole + fraction < 19 { mantissa = mantissa * 10 + UInt64(byte - 48) }
            fraction += 1
            next()
        }
        guard fraction > 0 else { throw Failure.invalid }
        if byte != 101, byte != 69, whole + fraction <= 19, mantissa <= 1 << 53 {
            let value = Double(mantissa) / Self.powers[fraction]
            let scalar = negative ? -value : value
            if strict { return .double(scalar) }
            if scalar == 0 { return .int(0) }
            if scalar.rounded(.towardZero) == scalar,
               let integer = exactInteger(bytes[significandStart..<cursor], negative: negative, digits: whole + fraction, shift: -fraction) {
                return .int(integer)
            }
            return .double(scalar)
        }
        return try finishNumber(start: start, negative: negative, significandStart: significandStart, whole: whole, fraction: fraction)
    }

    @inline(never)
    private mutating func finishNumber(start: Int, negative: Bool, significandStart: Int, whole: Int, fraction: Int) throws -> Value {
        let significandEnd = cursor
        var exponent = 0
        if take(101) || take(69) {
            let negExponent = take(45)
            if !negExponent { _ = take(43) }
            let exponentStart = cursor
            guard digits() > 0 else { throw Failure.invalid }
            exponent = Int(String(decoding: bytes[exponentStart..<cursor], as: UTF8.self)) ?? 100_000
            exponent = min(exponent, 100_000) * (negExponent ? -1 : 1)
        }
        guard let scalar = Double(String(decoding: bytes[start..<cursor], as: UTF8.self)), scalar.isFinite else { throw Failure.invalid }
        if strict { return .double(scalar) }
        if scalar == 0 { return .int(0) }
        if scalar.rounded(.towardZero) == scalar,
           let integer = exactInteger(bytes[significandStart..<significandEnd], negative: negative,
                                      digits: whole + fraction, shift: exponent - fraction) {
            return .int(integer)
        }
        return .double(scalar)
    }

    private func exactInteger(_ significand: ArraySlice<UInt8>, negative: Bool, digits: Int, shift: Int) -> Int? {
        guard (-digits...19).contains(shift) else { return nil }
        let kept = digits + min(shift, 0)
        var magnitude: UInt64 = 0
        for (index, byte) in significand.lazy.filter({ $0 != 46 }).enumerated() {
            if index >= kept {
                guard byte == 48 else { return nil }
            } else {
                let (scaled, overflow) = magnitude.multipliedReportingOverflow(by: 10)
                let (sum, sumOverflow) = scaled.addingReportingOverflow(UInt64(byte - 48))
                guard !overflow, !sumOverflow else { return nil }
                magnitude = sum
            }
        }
        for _ in 0..<max(shift, 0) {
            let (scaled, overflow) = magnitude.multipliedReportingOverflow(by: 10)
            guard !overflow else { return nil }
            magnitude = scaled
        }
        if negative, magnitude == UInt64(Int.max) + 1 { return Int.min }
        guard let value = Int(exactly: magnitude) else { return nil }
        return negative ? -value : value
    }
}
