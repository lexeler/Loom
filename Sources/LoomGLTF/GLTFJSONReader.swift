import Foundation

enum JValue {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JValue])
    case object(JObject)
    indirect case foundation(Any)
}

struct JObject: Sequence, ExpressibleByDictionaryLiteral {
    struct Field {
        let key: String
        let value: JValue
    }
    private enum Storage {
        case fields([Field])
        case foundation([String: Any])
    }
    private static let maxUnsorted = 8
    private let storage: Storage

    init(dictionaryLiteral elements: (String, JValue)...) { storage = .fields(elements.map { Field(key: $0, value: $1) }) }

    init(_ values: [String: Any]) { storage = .foundation(values) }

    init?(fields: [Field]) {
        let isWide = fields.count > Self.maxUnsorted
        let fields = isWide ? fields.sorted { Self.isOrdered($0.key, $1.key) } : fields
        let isRepeated = isWide
            ? zip(fields, fields.dropFirst()).contains { Self.isSame($0.key, $1.key) }
            : fields.indices.contains { index in fields[..<index].contains { Self.isSame($0.key, fields[index].key) } }
        if isRepeated { return nil }
        storage = .fields(fields)
    }

    var isEmpty: Bool {
        switch storage {
        case let .fields(fields): return fields.isEmpty
        case let .foundation(values): return values.isEmpty
        }
    }

    subscript(key: String) -> JValue? {
        switch storage {
        case let .foundation(values): return values[key].map(JValue.foundation)
        case let .fields(fields):
            guard fields.count > Self.maxUnsorted else { return fields.first { Self.isSame($0.key, key) }?.value }
            var low = 0, high = fields.count
            while low < high {
                let middle = (low + high) / 2
                if Self.isOrdered(fields[middle].key, key) { low = middle + 1 } else { high = middle }
            }
            return low < fields.count && Self.isSame(fields[low].key, key) ? fields[low].value : nil
        }
    }

    private static func isASCII(_ key: String) -> Bool { key.utf8.count == key.utf16.count }

    private static func isSame(_ first: String, _ second: String) -> Bool {
        guard first.utf8.count == second.utf8.count else { return false }
        return isASCII(first) && isASCII(second) ? first == second : first.utf8.elementsEqual(second.utf8)
    }

    private static func isOrdered(_ first: String, _ second: String) -> Bool {
        isASCII(first) && isASCII(second) ? first < second : first.utf8.lexicographicallyPrecedes(second.utf8)
    }

    func makeIterator() -> IndexingIterator<[(key: String, value: JValue)]> {
        switch storage {
        case let .fields(fields): return fields.map { (key: $0.key, value: $0.value) }.makeIterator()
        case let .foundation(values): return values.map { (key: $0, value: .foundation($1)) }.makeIterator()
        }
    }
}

struct GLTFJSONReader {
    private static let maxValues = 1 << 20
    private static let maxDepth = 128
    private static let maxShortNumber = 17
    private static let powers: [Double] = [
        1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22
    ]

    private let bytes: [UInt8]
    private var cursor = 0
    private var room = maxValues
    private var longNumbers: ArraySlice<Double>?
    private var values: [JValue] = []
    private var fields: [JObject.Field] = []

    init(_ data: Data) { bytes = [UInt8](data) }

    mutating func root(depth: Int) -> JObject? {
        skipSpace()
        guard case let .object(root)? = value(depth: min(depth, Self.maxDepth)) else { return nil }
        skipSpace()
        return cursor == bytes.count ? root : nil
    }

    private var byte: UInt8? { cursor < bytes.count ? bytes[cursor] : nil }

    private mutating func take(_ expected: UInt8) -> Bool {
        guard byte == expected else { return false }
        cursor += 1
        return true
    }

    private mutating func skipSpace() {
        while let byte, byte == 32 || byte == 10 || byte == 13 || byte == 9 { cursor += 1 }
    }

    private mutating func value(depth: Int) -> JValue? {
        guard room > 0, let byte else { return nil }
        room -= 1
        switch byte {
        case 34: return string().map(JValue.string)
        case 45, 48...57: return number().map(JValue.number)
        case 91: return depth > 0 ? array(depth: depth - 1) : nil
        case 123: return depth > 0 ? object(depth: depth - 1) : nil
        case 110: return word("null") ? .null : nil
        case 116: return word("true") ? .bool(true) : nil
        case 102: return word("false") ? .bool(false) : nil
        default: return nil
        }
    }

    private mutating func word(_ text: StaticString) -> Bool {
        for expected in text.description.utf8 where !take(expected) { return false }
        return true
    }

    private mutating func array(depth: Int) -> JValue? {
        cursor += 1
        skipSpace()
        if take(93) { return .array([]) }
        let first = values.count
        while let value = value(depth: depth) {
            values.append(value)
            skipSpace()
            if take(93) {
                let list = Array(values[first...])
                values.removeLast(list.count)
                return .array(list)
            }
            guard take(44) else { return nil }
            skipSpace()
        }
        return nil
    }

    private mutating func object(depth: Int) -> JValue? {
        cursor += 1
        skipSpace()
        if take(125) { return .object([:]) }
        let first = fields.count
        while byte == 34, let key = string() {
            skipSpace()
            guard take(58) else { return nil }
            skipSpace()
            guard let value = value(depth: depth) else { return nil }
            fields.append(JObject.Field(key: key, value: value))
            skipSpace()
            if take(125) {
                let object = JObject(fields: Array(fields[first...]))
                fields.removeLast(fields.count - first)
                return object.map(JValue.object)
            }
            guard take(44) else { return nil }
            skipSpace()
        }
        return nil
    }

    private mutating func string() -> String? {
        cursor += 1
        let start = cursor
        var unescaped: [UInt8] = []
        var rest = start
        while let byte, byte >= 32, byte != 34 {
            cursor += 1
            guard byte == 92 else { continue }
            if rest < cursor - 1 { unescaped += bytes[rest..<cursor - 1] }
            guard let scalar = escape() else { return nil }
            if scalar.isASCII { unescaped.append(UInt8(scalar.value)) } else { unescaped += Array(String(scalar).utf8) }
            rest = cursor
        }
        guard take(34) else { return nil }
        if rest == start { return text(bytes[start..<cursor - 1]) }
        unescaped += bytes[rest..<cursor - 1]
        return text(unescaped[...])
    }

    private func text(_ bytes: ArraySlice<UInt8>) -> String? {
        let text = String(decoding: bytes, as: UTF8.self)
        if bytes.allSatisfy({ $0 < 128 }) { return text }
        return text.utf8.elementsEqual(bytes) && text.unicodeScalars.first != "\u{feff}" ? text : nil
    }

    private mutating func escape() -> Unicode.Scalar? {
        guard let byte else { return nil }
        cursor += 1
        switch byte {
        case 34, 47, 92: return Unicode.Scalar(byte)
        case 98: return "\u{8}"
        case 102: return "\u{c}"
        case 110: return "\n"
        case 114: return "\r"
        case 116: return "\t"
        case 117:
            guard let first = hexUnit() else { return nil }
            guard (0xd800...0xdbff).contains(first) else { return Unicode.Scalar(first) }
            guard take(92), take(117), let second = hexUnit(), (0xdc00...0xdfff).contains(second) else { return nil }
            return Unicode.Scalar(0x10000 + ((first - 0xd800) << 10) + second - 0xdc00)
        default: return nil
        }
    }

    private mutating func hexUnit() -> UInt32? {
        var unit: UInt32 = 0
        for _ in 0..<4 {
            guard let byte, let digit = Character(Unicode.Scalar(byte)).hexDigitValue else { return nil }
            unit = unit << 4 | UInt32(digit)
            cursor += 1
        }
        return unit
    }

    private mutating func digits(_ mantissa: inout UInt64) -> Int {
        let start = cursor
        while let byte, byte >= 48, byte <= 57 {
            mantissa = mantissa &* 10 &+ UInt64(byte - 48)
            cursor += 1
        }
        return cursor - start
    }

    private mutating func number() -> Double? {
        let start = cursor
        let negative = take(45)
        var mantissa: UInt64 = 0
        if !take(48), digits(&mantissa) == 0 { return nil }
        var power = 0
        if take(46) {
            power = -digits(&mantissa)
            if power == 0 { return nil }
        }
        let length = cursor - start
        var isSimple = power == 0
        if take(101) || take(69) {
            let isDown = take(45)
            if !isDown { _ = take(43) }
            var exponent: UInt64 = 0
            guard (1...3).contains(digits(&exponent)) else { return nil }
            power += isDown ? -Int(exponent) : Int(exponent)
            isSimple = false
        }
        guard length <= Self.maxShortNumber else { return longNumber(from: start) }
        if isSimple { return Double(negative ? -Int64(mantissa) : Int64(mantissa)) }
        var value = Double(mantissa)
        if mantissa <= 1 << 53, abs(power) < Self.powers.count {
            value = power < 0 ? value / Self.powers[-power] : value * Self.powers[power]
            return negative ? -value : value
        }
        guard let parsed = Double(String(decoding: bytes[start..<cursor], as: UTF8.self)), parsed.isFinite else { return nil }
        return parsed
    }

    private mutating func longNumber(from start: Int) -> Double? {
        if longNumbers == nil {
            guard let found = readLongNumbers(from: start) else { return nil }
            longNumbers = found[...]
        }
        guard let next = longNumbers?.popFirst(), next.isFinite else { return nil }
        return next
    }

    private func readLongNumbers(from start: Int) -> [Double]? {
        var list: [UInt8] = [91]
        var index = start
        while index < bytes.count {
            let first = bytes[index]
            let begin = index
            index += 1
            if first == 34 {
                while index < bytes.count, bytes[index] != 34 { index += bytes[index] == 92 ? 2 : 1 }
                index += 1
            } else if first == 45 || (first >= 48 && first <= 57) {
                while index < bytes.count, bytes[index] == 46 || (bytes[index] >= 48 && bytes[index] <= 57) { index += 1 }
                let isLong = index - begin > Self.maxShortNumber
                while index < bytes.count, [43, 45, 69, 101].contains(bytes[index]) || (bytes[index] >= 48 && bytes[index] <= 57) { index += 1 }
                if isLong {
                    if list.count > 1 { list.append(44) }
                    list += bytes[begin..<index]
                }
            }
        }
        list.append(93)
        guard let values = (try? JSONSerialization.jsonObject(with: Data(list))) as? [NSNumber] else { return nil }
        return values.map(\.doubleValue)
    }
}
