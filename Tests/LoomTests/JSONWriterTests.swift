import Foundation
import LoomCore
import XCTest

final class JSONWriterTests: XCTestCase {
    private struct Random {
        var state: UInt64

        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }

        mutating func pick(_ count: Int) -> Int { Int(next() % UInt64(count)) }

        mutating func one<T>(of items: [T]) -> T { items[pick(items.count)] }
    }

    private let doubles: [Double] = [0, -0.0, 1, -1, 0.1, 19.99, 0.30000000000000004, 1e15, 1e16, 1e17, 1e21, 9_007_199_254_740_991, 9_007_199_254_740_992, 1e-4, 1e-5, 1e-7, 5e-324, .greatestFiniteMagnitude]
    private let pieces = ["a", "Z", "0", "10", " ", "_", "/", "\\", "\"", "\n", "\r", "\t", "\0", "\u{8}", "\u{c}", "\u{1f}", "\u{7f}", "\u{85}", "\u{a0}", "é", "e\u{301}", "Привет", "«", "—", "\u{2028}", "👩🏽‍💻", "\u{ffff}", "</script>", "{}", ","]
    private let letters = ["a", "B", "z", "Q", "ж", "Я", "0", "7", "12", "_", "/", "\"", "\n"]
    private let names = ["id", "ID", "name", "messageId", "messages", "aB", "aa", "Ab", "a1", "a2", "a10", "a02", "x_1", "$enum", "", " ", "é", "e", "f", "ключ", "Ключ", "a/b", "a\"b", "a\\b", "line\n", "１", "ß", "ss"]

    private func text(_ random: inout Random, _ source: [String], _ most: Int) -> String {
        (0..<random.pick(most + 1)).map { _ in random.one(of: source) }.joined()
    }

    private func value(_ random: inout Random, _ depth: Int) -> Value {
        switch random.pick(depth > 0 ? 11 : 7) {
        case 0: return .null
        case 1: return .bool(random.pick(2) == 0)
        case 2: return .int(Int(truncatingIfNeeded: Int64(bitPattern: random.next()) >> Int64(random.pick(64))))
        case 3: return .double(random.one(of: doubles))
        case 4: return .double(Double(random.pick(2_000_000) - 1_000_000) / random.one(of: [1, 7, 8, 100, 1000]))
        case 5, 6: return .string(text(&random, pieces, 8))
        case 7, 8: return .list((0..<random.one(of: [0, 1, 2, 5, 40])).map { _ in value(&random, depth - 1) })
        default:
            var fields: [String: Value] = [:]
            for _ in 0..<random.one(of: [0, 1, 2, 4, 14]) {
                fields[random.pick(4) == 0 ? text(&random, letters, 4) : random.one(of: names)] = value(&random, depth - 1)
            }
            return .record(LoomRecord(fields))
        }
    }

    private func check(_ value: Value, _ what: @autoclosure () -> String = "", line: UInt = #line) {
        XCTAssertEqual(LoomJSON.encode(value).map { Data($0.utf8) }, LoomJSON.encodeWithFoundation(value).map { Data($0.utf8) }, what(), line: line)
    }

    func testRandomValuesHaveTheBytesOfFoundation() {
        var random = Random(state: 0x5eed)
        for index in 0..<4_000 { check(value(&random, index % 5), "\(index)") }
    }

    func testEveryNumberHasTheBytesOfFoundation() throws {
        for number in doubles { check(.list([.double(number), .double(-number)]), "\(number)") }
        for number in [Int.min, Int.min + 1, -10, -1, 0, 9, 10, 99, 100, Int.max] {
            check(.int(number))
            XCTAssertEqual(LoomJSON.encode(.int(number)), "\(number)")
        }
        for number in [Double.nan, .infinity, -.infinity] { XCTAssertNil(LoomJSON.encode(.list([.double(number)]))) }
    }

    func testEveryCharacterHasTheBytesOfFoundation() throws {
        for code in Array(UInt32(0)..<0x2100) + [0xfeff, 0xfffd, 0xfffe, 0x1f986] {
            let character = String(try XCTUnwrap(Unicode.Scalar(code)))
            check(.list([.string(character), .string("ab\(character)c")]), "U+\(String(code, radix: 16))")
        }
        for code in UInt32(0)..<0x180 {
            let character = String(try XCTUnwrap(Unicode.Scalar(code)))
            check(.record([character: .int(1), "m": .int(2)]), "key U+\(String(code, radix: 16))")
            check(.record(["a\(character)": .record([:])]), "one key U+\(String(code, radix: 16))")
        }
    }

    func testKeysThatLookTheSameKeepTheBytesOfFoundation() {
        let twins = LoomShape.of(sorted: ["e\u{301}", "\u{e9}"])
        check(.record(LoomRecord(shape: twins, values: [.int(1), .int(1)])))
        check(.list([.record(["a": .int(1)]), .record(LoomRecord(shape: twins, values: [.int(2), .int(2)]))]))
    }

    func testTheOrderOfKeysIsRightAgainAfterManyOtherRecords() {
        let first = Value.record(["b2": .int(1), "b10": .int(2), "B1": .int(3)])
        check(first)
        for index in 0..<400 { check(.record(Dictionary(uniqueKeysWithValues: (0..<12).map { ("a long key number \(index) and \($0)", Value.int($0)) }))) }
        check(.list((0..<1_100).map { .record(["first \($0)": .int($0), "second": .null]) }))
        check(.list((0..<4_000).map { .record(["\($0)": .int($0)]) }))
        check(first)
    }

    func testTheLimitsStay() throws {
        func nested(_ depth: Int, _ wrap: (Value) -> Value) -> Value { (0..<depth).reduce(.int(1)) { value, _ in wrap(value) } }
        XCTAssertNotNil(LoomJSON.encode(nested(24) { .list([$0]) }))
        XCTAssertNil(LoomJSON.encode(nested(25) { .list([$0]) }))
        XCTAssertNotNil(LoomJSON.encode(nested(24) { .record(["k": $0]) }))
        XCTAssertNil(LoomJSON.encode(nested(25) { .record(["k": $0]) }))
        XCTAssertNotNil(LoomJSON.encode(.list(Array(repeating: .list([]), count: 8_191))))
        XCTAssertNil(LoomJSON.encode(.list(Array(repeating: .list([]), count: 8_192))))
        XCTAssertEqual(LoomJSON.encode(.string(String(repeating: "é", count: 32_767)))?.utf8.count, 65_536)
        XCTAssertNil(LoomJSON.encode(.string(String(repeating: "é", count: 32_768))))
        XCTAssertEqual(LoomJSON.encode(.string(String(repeating: "/", count: 32_767)))?.utf8.count, 65_536)
        XCTAssertNil(LoomJSON.encode(.string(String(repeating: "/", count: 32_767) + "a")))
    }

    func testManyThreadsWriteTheSameText() {
        let values = (0..<200).map { index in Value.record(["index": .int(index), "thread key \(index % 40)": .double(0.5), "name": .string("a/b")]) }
        let expected = values.map(LoomJSON.encodeWithFoundation)
        let wrong = NSLock()
        var count = 0
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let bad = zip(values, expected).filter { LoomJSON.encode($0) != $1 }.count
            wrong.lock()
            count += bad
            wrong.unlock()
        }
        XCTAssertEqual(count, 0)
    }
}
