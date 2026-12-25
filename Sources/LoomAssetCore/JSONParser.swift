import Foundation
import LoomAssetWire

public enum LoomAssetJSONParser {
    public static func parse(_ data: Data, limits: LoomAssetValuePayload.Limits, requiresRecord: Bool,
                             uniqueKeys: Bool = false) throws -> LoomAssetValue {
        typealias Failure = LoomAssetValuePayload.Failure
        guard data.count <= limits.inputBytes else { throw Failure.malformed }
        var parser = Parser([UInt8](data), maxContainerDepth: limits.depth + (requiresRecord ? 1 : 0),
                            remaining: limits.nodes, uniqueKeys: uniqueKeys)
        parser.skipByteOrderMark()
        parser.skipWhitespace()
        if requiresRecord {
            guard parser.pos < parser.count, parser.bytes[parser.pos] == 0x7B else { throw Failure.malformed }
        }
        let result = try parser.parseValue(depth: limits.depth, containerDepth: 0)
        parser.skipWhitespace()
        guard parser.pos == parser.count else { throw Failure.malformed }
        return result
    }

    private static let pow10: [Double] = [
        1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10,
        1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22
    ]

    private struct Parser {
        typealias Failure = LoomAssetValuePayload.Failure

        let bytes: [UInt8]
        let count: Int
        var pos = 0
        let maxContainerDepth: Int
        var remaining: Int
        let uniqueKeys: Bool
        var stringBuffer: [UInt8] = []

        init(_ bytes: [UInt8], maxContainerDepth: Int, remaining: Int, uniqueKeys: Bool) {
            self.bytes = bytes
            self.count = bytes.count
            self.maxContainerDepth = maxContainerDepth
            self.remaining = remaining
            self.uniqueKeys = uniqueKeys
        }

        mutating func skipByteOrderMark() {
            if count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
                pos = 3
            }
        }

        @inline(__always)
        mutating func skipWhitespace() {
            while pos < count {
                let b = bytes[pos]
                if b > 0x20 { return }
                if b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09 {
                    pos &+= 1
                } else {
                    return
                }
            }
        }

        mutating func parseValue(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
            guard depth >= 0, remaining > 0, pos < count else { throw Failure.malformed }
            remaining &-= 1
            let b = bytes[pos]
            switch b {
            case 0x7B:
                return try parseObject(depth: depth, containerDepth: containerDepth)
            case 0x5B:
                return try parseArray(depth: depth, containerDepth: containerDepth)
            case 0x22:
                return .string(try parseString())
            case 0x74:
                guard pos &+ 4 <= count,
                      bytes[pos &+ 1] == 0x72,
                      bytes[pos &+ 2] == 0x75,
                      bytes[pos &+ 3] == 0x65 else { throw Failure.malformed }
                pos &+= 4
                return .bool(true)
            case 0x66:
                guard pos &+ 5 <= count,
                      bytes[pos &+ 1] == 0x61,
                      bytes[pos &+ 2] == 0x6C,
                      bytes[pos &+ 3] == 0x73,
                      bytes[pos &+ 4] == 0x65 else { throw Failure.malformed }
                pos &+= 5
                return .bool(false)
            case 0x6E:
                guard pos &+ 4 <= count,
                      bytes[pos &+ 1] == 0x75,
                      bytes[pos &+ 2] == 0x6C,
                      bytes[pos &+ 3] == 0x6C else { throw Failure.malformed }
                pos &+= 4
                return .null
            case 0x2D, 0x30...0x39:
                return try parseNumber()
            default:
                throw Failure.malformed
            }
        }

        private mutating func parseObject(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
            guard containerDepth < maxContainerDepth else { throw Failure.malformed }
            pos &+= 1
            skipWhitespace()
            guard pos < count else { throw Failure.malformed }
            var dict: [String: LoomAssetValue] = [:]
            if bytes[pos] == 0x7D {
                pos &+= 1
                return .record(dict)
            }
            let childDepth = depth &- 1
            let nextContainer = containerDepth &+ 1
            while true {
                guard pos < count, bytes[pos] == 0x22 else { throw Failure.malformed }
                let key = try parseString()
                let repeated = dict.index(forKey: key) != nil
                if uniqueKeys && repeated { throw Failure.malformed }
                skipWhitespace()
                guard pos < count, bytes[pos] == 0x3A else { throw Failure.malformed }
                pos &+= 1
                skipWhitespace()
                let value = try parseValue(depth: childDepth, containerDepth: nextContainer)
                if !repeated { dict[key] = value }
                skipWhitespace()
                guard pos < count else { throw Failure.malformed }
                let next = bytes[pos]
                if next == 0x2C {
                    pos &+= 1
                    skipWhitespace()
                    if pos < count, bytes[pos] == 0x7D {
                        pos &+= 1
                        return .record(dict)
                    }
                } else if next == 0x7D {
                    pos &+= 1
                    return .record(dict)
                } else {
                    throw Failure.malformed
                }
            }
        }

        private mutating func parseArray(depth: Int, containerDepth: Int) throws -> LoomAssetValue {
            guard containerDepth < maxContainerDepth else { throw Failure.malformed }
            pos &+= 1
            skipWhitespace()
            guard pos < count else { throw Failure.malformed }
            var list: [LoomAssetValue] = []
            if bytes[pos] == 0x5D {
                pos &+= 1
                return .list(list)
            }
            let childDepth = depth &- 1
            let nextContainer = containerDepth &+ 1
            while true {
                list.append(try parseValue(depth: childDepth, containerDepth: nextContainer))
                skipWhitespace()
                guard pos < count else { throw Failure.malformed }
                let next = bytes[pos]
                if next == 0x2C {
                    pos &+= 1
                    skipWhitespace()
                    if pos < count, bytes[pos] == 0x5D {
                        pos &+= 1
                        return .list(list)
                    }
                } else if next == 0x5D {
                    pos &+= 1
                    return .list(list)
                } else {
                    throw Failure.malformed
                }
            }
        }

        @inline(__always)
        private func utf8SequenceLength(at index: Int, lead: UInt8) -> Int {
            if lead >= 0xC2 && lead <= 0xDF {
                guard index &+ 1 < count else { return 0 }
                let b1 = bytes[index &+ 1]
                return (b1 & 0xC0) == 0x80 ? 2 : 0
            }
            if lead >= 0xE0 && lead <= 0xEF {
                guard index &+ 2 < count else { return 0 }
                let b1 = bytes[index &+ 1]
                let b2 = bytes[index &+ 2]
                guard (b2 & 0xC0) == 0x80 else { return 0 }
                if lead == 0xE0 { return (b1 >= 0xA0 && b1 <= 0xBF) ? 3 : 0 }
                if lead == 0xED { return (b1 >= 0x80 && b1 <= 0x9F) ? 3 : 0 }
                return (b1 & 0xC0) == 0x80 ? 3 : 0
            }
            if lead >= 0xF0 && lead <= 0xF4 {
                guard index &+ 3 < count else { return 0 }
                let b1 = bytes[index &+ 1]
                let b2 = bytes[index &+ 2]
                let b3 = bytes[index &+ 3]
                guard (b2 & 0xC0) == 0x80, (b3 & 0xC0) == 0x80 else { return 0 }
                if lead == 0xF0 { return (b1 >= 0x90 && b1 <= 0xBF) ? 4 : 0 }
                if lead == 0xF4 { return (b1 >= 0x80 && b1 <= 0x8F) ? 4 : 0 }
                return (b1 & 0xC0) == 0x80 ? 4 : 0
            }
            return 0
        }

        private mutating func parseString() throws -> String {
            pos &+= 1
            let start = pos
            while pos < count {
                let b = bytes[pos]
                if b == 0x22 {
                    let result = String(decoding: bytes[start..<pos], as: UTF8.self)
                    pos &+= 1
                    return result
                }
                if b == 0x5C {
                    return try parseEscapedString(start: start)
                }
                if b < 0x20 {
                    throw Failure.malformed
                }
                if b < 0x80 {
                    pos &+= 1
                } else {
                    let seqLen = utf8SequenceLength(at: pos, lead: b)
                    guard seqLen > 0 else { throw Failure.malformed }
                    pos &+= seqLen
                }
            }
            throw Failure.malformed
        }

        private mutating func parseEscapedString(start: Int) throws -> String {
            stringBuffer.removeAll(keepingCapacity: true)
            if pos > start {
                stringBuffer.append(contentsOf: bytes[start..<pos])
            }
            while pos < count {
                let b = bytes[pos]
                if b == 0x22 {
                    pos &+= 1
                    return String(decoding: stringBuffer, as: UTF8.self)
                }
                if b == 0x5C {
                    pos &+= 1
                    guard pos < count else { throw Failure.malformed }
                    let esc = bytes[pos]
                    pos &+= 1
                    switch esc {
                    case 0x22: stringBuffer.append(0x22)
                    case 0x5C: stringBuffer.append(0x5C)
                    case 0x2F: stringBuffer.append(0x2F)
                    case 0x62: stringBuffer.append(0x08)
                    case 0x66: stringBuffer.append(0x0C)
                    case 0x6E: stringBuffer.append(0x0A)
                    case 0x72: stringBuffer.append(0x0D)
                    case 0x74: stringBuffer.append(0x09)
                    case 0x75:
                        let u1 = try parseHex4()
                        if u1 >= 0xD800 && u1 <= 0xDBFF {
                            guard pos &+ 2 <= count, bytes[pos] == 0x5C, bytes[pos &+ 1] == 0x75 else { throw Failure.malformed }
                            pos &+= 2
                            let u2 = try parseHex4()
                            guard u2 >= 0xDC00 && u2 <= 0xDFFF else { throw Failure.malformed }
                            let scalar = 0x10000 &+ ((u1 &- 0xD800) &<< 10) &+ (u2 &- 0xDC00)
                            appendUTF8(scalar)
                        } else if u1 >= 0xDC00 && u1 <= 0xDFFF {
                            throw Failure.malformed
                        } else {
                            appendUTF8(u1)
                        }
                    default:
                        throw Failure.malformed
                    }
                } else if b < 0x20 {
                    throw Failure.malformed
                } else if b < 0x80 {
                    let runStart = pos
                    pos &+= 1
                    while pos < count {
                        let c = bytes[pos]
                        if c < 0x20 || c >= 0x80 || c == 0x22 || c == 0x5C { break }
                        pos &+= 1
                    }
                    stringBuffer.append(contentsOf: bytes[runStart..<pos])
                } else {
                    let seqLen = utf8SequenceLength(at: pos, lead: b)
                    guard seqLen > 0 else { throw Failure.malformed }
                    stringBuffer.append(contentsOf: bytes[pos..<(pos &+ seqLen)])
                    pos &+= seqLen
                }
            }
            throw Failure.malformed
        }

        @inline(__always)
        private mutating func parseHex4() throws -> UInt32 {
            guard pos &+ 4 <= count else { throw Failure.malformed }
            var value: UInt32 = 0
            for offset in 0..<4 {
                let c = bytes[pos &+ offset]
                let digit: UInt32
                if c >= 0x30 && c <= 0x39 {
                    digit = UInt32(c &- 0x30)
                } else if c >= 0x41 && c <= 0x46 {
                    digit = UInt32(c &- 0x37)
                } else if c >= 0x61 && c <= 0x66 {
                    digit = UInt32(c &- 0x57)
                } else {
                    throw Failure.malformed
                }
                value = (value &<< 4) | digit
            }
            pos &+= 4
            return value
        }

        @inline(__always)
        private mutating func appendUTF8(_ scalar: UInt32) {
            if scalar < 0x80 {
                stringBuffer.append(UInt8(scalar))
            } else if scalar < 0x800 {
                stringBuffer.append(UInt8(0xC0 | (scalar >> 6)))
                stringBuffer.append(UInt8(0x80 | (scalar & 0x3F)))
            } else if scalar < 0x10000 {
                stringBuffer.append(UInt8(0xE0 | (scalar >> 12)))
                stringBuffer.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
                stringBuffer.append(UInt8(0x80 | (scalar & 0x3F)))
            } else {
                stringBuffer.append(UInt8(0xF0 | (scalar >> 18)))
                stringBuffer.append(UInt8(0x80 | ((scalar >> 12) & 0x3F)))
                stringBuffer.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
                stringBuffer.append(UInt8(0x80 | (scalar & 0x3F)))
            }
        }

        private mutating func parseNumber() throws -> LoomAssetValue {
            let start = pos
            var negative = false
            if bytes[pos] == 0x2D {
                negative = true
                pos &+= 1
                guard pos < count else { throw Failure.malformed }
            }
            let first = bytes[pos]
            var intMag: UInt64 = 0
            var sigDigits = 0
            var overflow = false
            let maxMag: UInt64 = negative ? 9_223_372_036_854_775_808 : 9_223_372_036_854_775_807
            if first == 0x30 {
                pos &+= 1
                if pos < count {
                    let next = bytes[pos]
                    if next >= 0x30 && next <= 0x39 { throw Failure.malformed }
                }
            } else if first >= 0x31 && first <= 0x39 {
                intMag = UInt64(first &- 0x30)
                sigDigits = 1
                pos &+= 1
                let limitDiv10 = maxMag / 10
                let limitMod10 = maxMag % 10
                while pos < count {
                    let c = bytes[pos]
                    if c < 0x30 || c > 0x39 { break }
                    let d = UInt64(c &- 0x30)
                    sigDigits &+= 1
                    if !overflow {
                        if intMag > limitDiv10 || (intMag == limitDiv10 && d > limitMod10) {
                            overflow = true
                        } else {
                            intMag = intMag &* 10 &+ d
                        }
                    }
                    pos &+= 1
                }
            } else {
                throw Failure.malformed
            }

            var isFloat = false
            var fracDigits = 0
            var mantissa = intMag
            var exactFloat = !overflow && sigDigits <= 15
            if pos < count && bytes[pos] == 0x2E {
                isFloat = true
                pos &+= 1
                let fracStart = pos
                while pos < count {
                    let c = bytes[pos]
                    if c < 0x30 || c > 0x39 { break }
                    let d = UInt64(c &- 0x30)
                    fracDigits &+= 1
                    if exactFloat {
                        if mantissa != 0 || d != 0 {
                            sigDigits &+= 1
                            if sigDigits <= 15 {
                                mantissa = mantissa &* 10 &+ d
                            } else {
                                exactFloat = false
                            }
                        }
                    }
                    pos &+= 1
                }
                guard pos > fracStart else { throw Failure.malformed }
            }
            var expVal = 0
            if pos < count && (bytes[pos] == 0x65 || bytes[pos] == 0x45) {
                isFloat = true
                pos &+= 1
                var expNeg = false
                if pos < count {
                    let sign = bytes[pos]
                    if sign == 0x2D {
                        expNeg = true
                        pos &+= 1
                    } else if sign == 0x2B {
                        pos &+= 1
                    }
                }
                let expStart = pos
                var expMag = 0
                while pos < count {
                    let c = bytes[pos]
                    if c < 0x30 || c > 0x39 { break }
                    if expMag < 1000 {
                        expMag = expMag &* 10 &+ Int(c &- 0x30)
                    } else {
                        exactFloat = false
                    }
                    pos &+= 1
                }
                guard pos > expStart else { throw Failure.malformed }
                expVal = expNeg ? -expMag : expMag
            }

            if !isFloat && !overflow {
                if negative {
                    return .int(intMag == 9_223_372_036_854_775_808 ? Int.min : -Int(intMag))
                }
                return .int(Int(intMag))
            }

            if exactFloat {
                let totalExp = expVal - fracDigits
                if totalExp >= -22 && totalExp <= 22 {
                    var value = Double(mantissa)
                    if totalExp > 0 {
                        value *= LoomAssetJSONParser.pow10[totalExp]
                    } else if totalExp < 0 {
                        value /= LoomAssetJSONParser.pow10[-totalExp]
                    }
                    if negative { value = -value }
                    if abs(value) < 1e16, let intValue = Int(exactly: value) {
                        return .int(intValue)
                    }
                    return .double(value)
                }
            }

            let text = String(decoding: bytes[start..<pos], as: UTF8.self)
            guard let value = Double(text), value.isFinite else { throw Failure.malformed }
            if abs(value) < 1e16, let intValue = Int(exactly: value) {
                return .int(intValue)
            }
            return .double(value)
        }
    }
}
