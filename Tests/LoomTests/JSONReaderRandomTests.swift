import Foundation
import XCTest
@testable import LoomCore

final class JSONReaderRandomTests: XCTestCase {
    private struct Random: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (state ^ (state >> 33)) &* 0xff51afd7ed558ccd
        }
    }

    private struct Sample {
        var text: String
        var value: Value
        var hasRepeatedKey = false
    }

    private static let keys = [("id", "id"), ("\\u0069d", "id"), ("name", "name"), ("é", "é"), ("\\u00e9", "é"), ("e\\u0301", "e\u{301}"),
                               ("", ""), ("tag", "tag"), ("line\\n", "line\n"), ("a key that needs its own storage", "a key that needs its own storage")]
    private static let scalars: [(String, Value)] = [
        ("null", .null), ("true", .bool(true)), ("false", .bool(false)), ("0", 0), ("-17", -17), ("9223372036854775807", .int(.max)), ("0.25", 0.25),
        ("-1.5e-3", -0.0015), ("12.50", 12.5), ("\"\"", ""), (#""plain text""#, "plain text"), (#""Кофе \ud83d\udce8 \"q\"\\\/""#, "Кофе 📨 \"q\"\\/")
    ]

    private func space(_ random: inout Random) -> String {
        ["", "", "", "", " ", "\n", "\t", "\r\n  "].randomElement(using: &random)!
    }

    private func record(_ keys: [(String, String)], depth: Int, _ random: inout Random) -> Sample {
        var fields: [String: Value] = [:]
        var parts: [String] = []
        var hasRepeatedKey = false
        for (written, key) in keys {
            let member = sample(depth: depth - 1, &random)
            parts.append("\(space(&random))\"\(written)\"\(space(&random)):\(space(&random))\(member.text)\(space(&random))")
            hasRepeatedKey = hasRepeatedKey || member.hasRepeatedKey || fields[key] != nil
            if fields[key] == nil { fields[key] = member.value }
        }
        return Sample(text: "{" + parts.joined(separator: ",") + "}", value: .record(fields), hasRepeatedKey: hasRepeatedKey)
    }

    private func list(_ items: [Sample]) -> Sample {
        Sample(text: "[" + items.map(\.text).joined(separator: ",") + "]", value: .list(items.map(\.value)), hasRepeatedKey: items.contains(where: \.hasRepeatedKey))
    }

    private func rows(depth: Int, _ random: inout Random) -> Sample {
        let usual = Array(Self.keys.shuffled(using: &random).prefix(Int.random(in: 0...6, using: &random)))
        return list((0..<Int.random(in: 1...6, using: &random)).map { _ in
            var keys = usual
            switch Int.random(in: 0..<8, using: &random) {
            case 0: keys.shuffle(using: &random)
            case 1: keys = keys.dropLast()
            case 2: keys.insert(Self.keys.randomElement(using: &random)!, at: Int.random(in: 0...keys.count, using: &random))
            default: break
            }
            return record(keys, depth: depth, &random)
        })
    }

    private func sample(depth: Int, _ random: inout Random) -> Sample {
        switch depth > 0 ? Int.random(in: 0..<10, using: &random) : 0 {
        case 0..<6:
            let (text, value) = Self.scalars.randomElement(using: &random)!
            return Sample(text: text, value: value)
        case 6, 7: return rows(depth: depth, &random)
        case 8: return list((0..<Int.random(in: 0...4, using: &random)).map { _ in sample(depth: depth - 1, &random) })
        default: return record(Self.keys.shuffled(using: &random).prefix(3).map { $0 }, depth: depth, &random)
        }
    }

    private func check(_ sample: Sample, file: StaticString = #filePath, line: UInt = #line) {
        func decode(uniqueKeys: Bool = false, strict: Bool = false) -> Value? {
            LoomJSON.decodeUTF8(Data(sample.text.utf8), maxBytes: 1 << 20, maxNodes: 100_000, uniqueKeys: uniqueKeys, strict: strict)
        }
        let unique = sample.hasRepeatedKey ? nil : sample.value
        XCTAssertEqual(spelling(decode()), spelling(sample.value), sample.text, file: file, line: line)
        XCTAssertEqual(spelling(decode(uniqueKeys: true)), spelling(unique), sample.text, file: file, line: line)
        XCTAssertEqual(spelling(decode(strict: true)), spelling(unique), sample.text, file: file, line: line)
    }

    private func spelling(_ value: Value?) -> [UInt8] {
        func text(_ value: Value) -> String {
            switch value {
            case let .double(number): return "double \(number.bitPattern)"
            case let .list(items): return "[" + items.map(text).joined(separator: ",") + "]"
            case let .record(fields): return "{" + fields.map { text(.string($0.key)) + ":" + text($0.value) }.joined(separator: ",") + "}"
            default: return "\(value)"
            }
        }
        return Array((value.map(text) ?? "rejected").utf8)
    }

    func testRowsKeepTheirKeysValuesAndSpelling() {
        var random = Random(state: 11)
        for _ in 0..<1000 { check(rows(depth: 3, &random)) }
    }

    func testManyLayoutsAndWideRecords() {
        var random = Random(state: 12)
        let names = (0..<90).map { ("key\($0)", "key\($0)") }
        for width in [15, 16, 17, 63, 64, 65, 90] {
            check(list((0..<4).map { record(Array($0 == 2 ? names.reversed().suffix(width) : names.prefix(width)), depth: 1, &random) }))
            check(list(names.prefix(width).map { record([$0, ("id", "id")], depth: 1, &random) }))
            check(record(Array(names.prefix(width)) + [names[width / 2]], depth: 1, &random))
        }
        check(list((0..<400).map { _ in record(Array(names.shuffled(using: &random).prefix(6)), depth: 1, &random) }))
    }

    func testFractionsAndExponentsRoundLikeTheStandardLibrary() throws {
        var random = Random(state: 13)
        var tokens = ["-0.0", "0e5", "9007199254740992.0", "9007199254740993.0", "9007199254740993e22", "1e22", "1e23", "123e-22", "123e-23",
                      "0.1", "1.7976931348623157e308", "5e-324", "1e-400", "0.00000000000000000001", "9999999999999999999.9", "18446744073709551616.5"]
        for _ in 0..<2000 {
            let whole = random.next() >> UInt64.random(in: 0..<64, using: &random), part = random.next() >> UInt64.random(in: 0..<64, using: &random)
            let zeros = String(repeating: "0", count: Int.random(in: 0...4, using: &random))
            tokens.append("\(Bool.random(using: &random) ? "-" : "")\(whole).\(zeros)\(part)")
            tokens.append("\(whole)e\(Int.random(in: -40...40, using: &random))")
            tokens.append("\(whole % 1000).\(part % 100_000)E+\(Int.random(in: 0...30, using: &random))")
        }
        for token in tokens {
            let expected = try XCTUnwrap(Double(token))
            guard case let .double(read)? = LoomJSON.decodeUTF8(Data(token.utf8), maxBytes: 128, maxNodes: 1, strict: true) else {
                XCTFail(token)
                continue
            }
            XCTAssertEqual(read.bitPattern, expected.bitPattern, token)
            XCTAssertEqual(LoomJSON.parse(token)?.asDouble, expected, token)
        }
        XCTAssertNil(LoomJSON.parse("1e400"))
    }

    func testDecimalFastPathPreservesBitsAndIntegerKinds() throws {
        let tokens = ["0.0", "-0.0", "1.25", "0.000000000000000001", "0.0000000000000000001",
                      "9007199254740991.0", "9007199254740992.0", "9007199254740993.0",
                      "123456789012345.67", "9999999999999999999.9", "1.25e-3", "-1.0E+3"]
        for token in tokens {
            let expected = try XCTUnwrap(Double(token))
            guard case let .double(actual)? = LoomJSON.decodeUTF8(Data(token.utf8), maxBytes: 128, maxNodes: 1, strict: true) else {
                XCTFail(token)
                continue
            }
            XCTAssertEqual(actual.bitPattern, expected.bitPattern, token)
            XCTAssertEqual(LoomJSON.parse(token)?.asDouble, expected, token)
        }
        XCTAssertEqual(LoomJSON.parse("42.000"), .int(42))
        XCTAssertEqual(LoomJSON.parse("-0.000"), .int(0))
        XCTAssertEqual(LoomJSON.parse("9223372036854775807.0"), .int(Int.max))
        XCTAssertEqual(LoomJSON.parse("-9223372036854775808.0"), .int(Int.min))
        for token in ["0.", "1.e2", "1.2e", "01.2", "-.5"] {
            XCTAssertNil(LoomJSON.parse(token), token)
        }
    }

    func testCutTextIsRejected() {
        var random = Random(state: 14)
        for _ in 0..<40 {
            let bytes = Array(rows(depth: 2, &random).text.utf8)
            for count in 0..<min(bytes.count, 500) { XCTAssertNil(LoomJSON.decodeUTF8(Data(bytes.prefix(count)), maxBytes: 1 << 20, maxNodes: 100_000)) }
        }
    }

    func testTheDeepestTextFitsASmallStack() {
        func nested(_ levels: Int, _ parts: [(String, String)]) -> Data {
            let used = (0..<levels).map { parts[$0 % parts.count] }
            return Data((used.map(\.0).joined() + "0" + used.reversed().map(\.1).joined()).utf8)
        }
        let list = ("[1,", "]"), record = (#"{"a":1,"b":"#, "}")
        let finished = expectation(description: "every text is read")
        let thread = Thread {
            for parts in [[list], [record], [list, record]] {
                for strict in [false, true] {
                    func reads(_ levels: Int) -> Bool {
                        LoomJSON.decodeUTF8(nested(levels, parts), maxBytes: 1 << 20, maxNodes: 200_000, maxDepth: 48, strict: strict) != nil
                    }
                    XCTAssertTrue(reads(48))
                    XCTAssertFalse(reads(49))
                    XCTAssertFalse(reads(100_000))
                }
            }
            finished.fulfill()
        }
        thread.stackSize = 512 << 10
        thread.start()
        wait(for: [finished], timeout: 60)
    }
}
