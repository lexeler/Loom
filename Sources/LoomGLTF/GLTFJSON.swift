import Foundation
import LoomWireBytes

enum J {
    static func parse(_ data: Data, maxDepth: Int) throws -> JObject {
        var reader = GLTFJSONReader(data)
        if let root = reader.root(depth: maxDepth) { return root }
        guard scanDepth(data, maxDepth: maxDepth) else {
            throw GLTFError.limitExceeded("JSON nesting is deeper than \(maxDepth)")
        }
        let value: Any
        do {
            value = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw GLTFError.malformed("JSON does not parse")
        }
        guard let root = object(.foundation(value)) else {
            throw GLTFError.malformed("JSON root is not an object")
        }
        return root
    }

    static func scanDepth(_ data: Data, maxDepth: Int) -> Bool {
        if #available(macOS 10.14.4, *) {
            let bytes = data.span
            return scanDepth(bytes.count, maxDepth: maxDepth) { bytes[$0] }
        }
        return scanDepth(data.count, maxDepth: maxDepth) { data[data.startIndex + $0] }
    }

    @inline(__always)
    private static func scanDepth(_ count: Int, maxDepth: Int, read: (Int) -> UInt8) -> Bool {
        var depth = 0
        var inString = false
        var escaped = false
        for index in 0..<count {
            let byte = read(index)
            if byte == 0 { return false }
            if inString {
                if escaped { escaped = false } else if byte == 0x5c { escaped = true } else if byte == 0x22 { inString = false }
                continue
            }
            switch byte {
            case 0x22: inString = true
            case 0x7b, 0x5b:
                depth += 1
                if depth > maxDepth { return false }
            case 0x7d, 0x5d:
                depth -= 1
                if depth < 0 { return false }
            default: break
            }
        }
        return true
    }

    static func object(_ v: JValue?) -> JObject? {
        switch v {
        case let .object(fields)?: return fields
        case let .foundation(raw)?: return (raw as? [String: Any]).map(JObject.init)
        default: return nil
        }
    }

    static func array(_ v: JValue?) -> [JValue]? {
        switch v {
        case let .array(list)?: return list
        case let .foundation(raw)?: return (raw as? [Any])?.map(JValue.foundation)
        default: return nil
        }
    }

    static func string(_ v: JValue?) -> String? {
        switch v {
        case let .string(text)?: return text
        case let .foundation(raw)?: return raw as? String
        default: return nil
        }
    }

    static func isBool(_ n: NSNumber) -> Bool {
        #if canImport(Darwin)
        return CFGetTypeID(n) == CFBooleanGetTypeID()
        #else
        return type(of: n) == type(of: NSNumber(value: true))
        #endif
    }

    static func number(_ v: JValue?) -> Double? {
        switch v {
        case let .number(d)?: return d
        case let .foundation(raw)?:
            guard let n = raw as? NSNumber, !isBool(n) else { return nil }
            return n.doubleValue.isFinite ? n.doubleValue : nil
        default: return nil
        }
    }

    static func index(_ v: JValue?) -> Int? {
        guard let d = number(v), d >= 0, d <= Double(Int32.max), d.rounded(.towardZero) == d else { return nil }
        return Int(d)
    }

    static func bool(_ v: JValue?) -> Bool? {
        switch v {
        case let .bool(flag)?: return flag
        case let .foundation(raw)?: return (raw as? NSNumber).flatMap { isBool($0) ? $0.boolValue : nil }
        default: return nil
        }
    }

    static func floats(_ v: JValue?, count: Int) -> [Float]? {
        guard let list = array(v), list.count == count else { return nil }
        var out = [Float](repeating: 0, count: count)
        for i in 0 ..< count {
            guard let d = number(list[i]), abs(d) <= Double(Float.greatestFiniteMagnitude) else { return nil }
            out[i] = Float(d)
        }
        return out
    }

    static func requires(_ root: JObject, _ names: [String]) -> Bool {
        array(root["extensionsRequired"])?.contains { string($0).map(names.contains) ?? false } ?? false
    }

    static func list(_ root: JObject, _ key: String, max: Int, what: @autoclosure () -> String) throws -> [JObject] {
        guard let raw = root[key] else { return [] }
        guard let list = array(raw) else { throw GLTFError.malformed("\(what()) is not an array") }
        guard list.count <= max else { throw GLTFError.limitExceeded("more than \(max) \(what())") }
        var out: [JObject] = []
        out.reserveCapacity(list.count)
        for item in list {
            guard let o = object(item) else { throw GLTFError.malformed("\(what()) entry is not an object") }
            out.append(o)
        }
        return out
    }

    static func optionalIndex(_ o: JObject, _ key: String, below count: Int, what: @autoclosure () -> String) throws -> Int? {
        guard let raw = o[key] else { return nil }
        guard let i = index(raw), i < count else { throw GLTFError.malformed("\(what()) \(key) is out of range") }
        return i
    }

    static func requiredIndex(_ o: JObject, _ key: String, below count: Int, what: @autoclosure () -> String) throws -> Int {
        guard let i = try optionalIndex(o, key, below: count, what: what()) else {
            throw GLTFError.malformed("\(what()) has no \(key)")
        }
        return i
    }
}

enum GLTFBytes {
    @inline(__always)
    static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        LoomWireBytes.word(data, at: data.startIndex + offset, as: UInt32.self)
    }
}
