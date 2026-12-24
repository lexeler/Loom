import Foundation
import LoomAssetWire

public enum LoomAssetJSONParser {
    public static func parse(_ data: Data, limits: LoomAssetValuePayload.Limits, requiresRecord: Bool,
                             uniqueKeys: Bool = false) throws -> LoomAssetValue {
        typealias Failure = LoomAssetValuePayload.Failure
        guard data.count <= limits.inputBytes else { throw Failure.malformed }
        let bytes = [UInt8](data)
        guard !bytes.contains(0), String(data: data, encoding: .utf8) != nil else { throw Failure.malformed }
        try checkStructure(bytes, maximumDepth: limits.depth + (requiresRecord ? 1 : 0), uniqueKeys: uniqueKeys)
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard !requiresRecord || object is [String: Any] else { throw Failure.malformed }
        var remaining = limits.nodes
        return try value(object, depth: limits.depth, remaining: &remaining)
    }

    private static func checkStructure(_ bytes: [UInt8], maximumDepth: Int, uniqueKeys: Bool) throws {
        typealias Failure = LoomAssetValuePayload.Failure
        var objects: [Bool] = []
        var keys: [Set<String>] = []
        var key: [UInt8] = []
        var expectsKey = false
        var quoted = false
        var escaped = false
        var hasEscape = false
        var collecting = false
        for byte in bytes {
            if quoted {
                if collecting { key.append(byte) }
                if escaped {
                    escaped = false
                } else if byte == 92 {
                    escaped = true
                    hasEscape = true
                } else if byte == 34 {
                    quoted = false
                    if collecting {
                        collecting = false
                        let text: String?
                        if hasEscape {
                            text = (try? JSONSerialization.jsonObject(with: Data([34] + key), options: [.fragmentsAllowed])) as? String
                        } else {
                            text = String(decoding: key.dropLast(), as: UTF8.self)
                        }
                        guard let text, keys[keys.count - 1].insert(text).inserted else { throw Failure.malformed }
                    }
                }
                continue
            }
            switch byte {
            case 34:
                quoted = true
                hasEscape = false
                collecting = uniqueKeys && expectsKey && objects.last == true
                if collecting { key.removeAll(keepingCapacity: true) }
                expectsKey = false
            case 91, 123:
                guard objects.count < maximumDepth else { throw Failure.malformed }
                objects.append(byte == 123)
                if uniqueKeys { keys.append([]) }
                expectsKey = byte == 123
            case 93, 125:
                guard let last = objects.popLast(), last == (byte == 125) else { throw Failure.malformed }
                if uniqueKeys { keys.removeLast() }
                expectsKey = false
            case 44:
                expectsKey = objects.last == true
            default:
                break
            }
        }
        guard !quoted, objects.isEmpty else { throw Failure.malformed }
    }

    #if canImport(Darwin)
    private static let trueNumber = true as NSNumber
    private static let falseNumber = false as NSNumber
    #endif

    private static func isBoolean(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        return number === trueNumber || number === falseNumber
        #else
        return String(cString: number.objCType) == "c"
        #endif
    }

    private static func double(_ number: NSNumber) -> Double {
        (number as? NSDecimalNumber).flatMap { Double($0.stringValue) } ?? number.doubleValue
    }

    private static func integer(_ number: NSNumber) -> Int? {
        #if canImport(Darwin)
        return Int(number.stringValue)
        #else
        let firstExponentForm = 1e16
        let value = double(number)
        return Int(number.stringValue) ?? (abs(value) < firstExponentForm ? Int(exactly: value) : nil)
        #endif
    }

    private static func value(_ object: Any, depth: Int, remaining: inout Int) throws -> LoomAssetValue {
        typealias Failure = LoomAssetValuePayload.Failure
        guard depth >= 0, remaining > 0 else { throw Failure.malformed }
        remaining -= 1
        switch object {
        case let objects as [Any]:
            guard objects.count <= remaining else { throw Failure.malformed }
            return .list(try objects.map { try value($0, depth: depth - 1, remaining: &remaining) })
        case let objects as [String: Any]:
            guard objects.count <= remaining else { throw Failure.malformed }
            return .record(try objects.mapValues { try value($0, depth: depth - 1, remaining: &remaining) })
        case let text as String:
            return .string(text)
        case let number as NSNumber:
            if isBoolean(number) { return .bool(number.boolValue) }
            if let integer = integer(number) { return .int(integer) }
            let value = double(number)
            guard value.isFinite else { throw Failure.malformed }
            return .double(value)
        case is NSNull:
            return .null
        default:
            throw Failure.malformed
        }
    }
}
