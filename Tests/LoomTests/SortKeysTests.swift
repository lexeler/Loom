import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SortKeysTests: XCTestCase {
    private struct Dice {
        var state: UInt64

        mutating func roll(_ sides: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % sides
        }
    }

    private func today(_ keys: [Value]) -> [Int] {
        keys.indices.sorted { VM.precedes(keys[$0], keys[$1], earlier: $0 < $1) }
    }

    private func isBefore(_ a: Value, _ b: Value) -> Bool {
        switch (a, b) {
        case let (.string(x), .string(y)): return x < y
        case let (.int(x), .int(y)): return x < y
        case let (.int(x), .double(y)): return y.magnitude < 0x1p62 ? x < Int(y.rounded(.up)) : y > 0
        case let (.double(x), .int(y)): return x.magnitude < 0x1p62 ? Int(x.rounded(.down)) < y : x < 0
        case let (.double(x), .double(y)): return x < y
        default: return false
        }
    }

    private func check(_ keys: [Value], _ place: String) throws -> Bool {
        var expected: [Int] = []
        for index in keys.indices {
            var at = expected.count
            while at > 0, isBefore(keys[index], keys[expected[at - 1]]) { at -= 1 }
            expected.insert(index, at: at)
        }
        let rows = keys.enumerated().map { Value.record(["key": $0.element, "place": .int($0.offset)]) }
        for (name, source) in [("sortBy", "sortBy(rows, row => row.key)"), ("body", "sortBy(rows, row => row.place < 0 ? 0 : row.key)"), ("sort", "sort(rows, \"key\")")] {
            let runtime = LoomRuntime(document: try LoomCompiler.compile("state rows = []\nstate out = []\non go() { out = map(\(source), row => row.place) }\nText(\"\")"), trust: .app)
            runtime.set("rows", .list(rows))
            XCTAssertTrue(runtime.handle("go"))
            XCTAssertEqual(runtime.value(of: "out"), .list(expected.map(Value.int)), "\(name) \(place), \(keys.count) keys, \(runtime.lastActionError ?? "no error")")
        }
        return LoomSortKeys.order(of: keys) != nil
    }

    func testRowsKeepTheOrderOfTheirWholeKeys() throws {
        let plain = ["a", "B", "z", "0", " ", "", "\0", "~", "й", "Ё", "и", "я", "é", "ÿ", "ß", "ơ", "ʿ", "ӿ", "«", "\u{a0}", "—", "\u{200d}", "漢", "你", "🎉", "\u{fe0f}"]
        let rare = ["e\u{301}", "\u{301}", "и\u{306}", "😀", "각", "\u{212B}", "\u{387}", "ω", "س", "\u{5b0}", "a\u{323}\u{302}", "a\u{302}\u{323}", "\u{2000}", "\u{2029}"]
        let numbers: [Value] = [.int(0), .double(-0.0), .double(0), .double(0.5), .int(1 << 53), .double(9_007_199_254_740_992), .double(.infinity), .double(-.infinity), .double(1e300), .int(-1), .double(-1), .double(-7.25)]
        var dice = Dice(state: 11), quick = 0
        for round in 0 ..< 400 {
            let count = 28 + dice.roll(30), isText = round % 2 == 0, hasRare = dice.roll(4) == 0, isLong = dice.roll(2) == 0
            let keys: [Value] = (0 ..< count).map { _ in
                guard isText else { return hasRare && dice.roll(9) == 0 ? .int((1 << 53) + 1) : numbers[dice.roll(numbers.count)] }
                let words = (0 ..< dice.roll(6)).map { _ in hasRare && dice.roll(9) == 0 ? rare[dice.roll(rare.count)] : plain[dice.roll(plain.count)] }
                return .string((isLong ? "Письмо " : "") + words.joined())
            }
            if try check(keys, "round \(round)") { quick += 1 }
        }
        XCTAssertGreaterThan(quick, 200)
    }

    func testManyListsHaveTodaysOrder() {
        let kinds: [[Value]] = [
            ["Анна", "Борис", "ёлка", "и\u{306}", "й", "\u{e9}", "e\u{301}", "z"].map(Value.string),
            ["ωμέγα", "άλφα", "βήτα", "\u{3ac}", "α\u{301}"].map(Value.string), ["سلام", "بيت", "أ", "ا\u{654}"].map(Value.string),
            ["漢字", "你好", "你", "漢", "\u{f900}", "豈"].map(Value.string), ["a\u{323}\u{302}", "a\u{302}\u{323}", "ậ", "a"].map(Value.string),
            [.double(0), .double(-0.0), .int(0), .double(.infinity), .double(0.1), .int(.max)], [.int(3), .int(-3), .int(.min), .int(.max), .int(0)],
            [.double(.nan), .double(1), .int(2), .null, .string("й"), .string("a"), .bool(true)],
        ]
        var dice = Dice(state: 5)
        for round in 0 ..< 4_000 {
            let kind = kinds[round % kinds.count], count = [31, 32, 33, 64][dice.roll(4)]
            let keys = (0 ..< count).map { _ in kind[dice.roll(kind.count)] }
            if let order = LoomSortKeys.order(of: keys) { XCTAssertEqual(order, today(keys), "round \(round)") }
            XCTAssertEqual(LoomSortKeys.order(of: Array(keys.prefix(31))) == nil, true)
        }
    }

    func testListsThatTakeTheQuickWayHaveTodaysOrder() throws {
        let names = ["Zoe", "Анна", "«Анна»", "Борис — друг", "ёлка", "Ёлка", "漢字", "你好", "Иван 🎉", "Ольга ❤\u{fe0f}", "⭐ Анна", "✅ Борис", "Қазақстан", "Việt Nam", "𝓐𝓷𝓷𝓪", "", "é", "Анна\u{a0}Б"].map(Value.string)
        let numbers: [Value] = [.int(3), .double(0.5), .double(-0.0), .int(0), .double(0), .double(.infinity), .double(-1e300), .int(-(1 << 53)), .double(3)]
        var dice = Dice(state: 23)
        for round in 0 ..< 600 {
            let count = 64 + dice.roll(137), isText = round % 2 == 0, kind = isText ? names : numbers
            var keys = (0 ..< count).map { _ in kind[dice.roll(kind.count)] }
            if round % 3 == 0 {
                keys = today(keys).map { keys[$0] }
                for _ in 0 ..< dice.roll(4) { keys.swapAt(count - 1 - dice.roll(6), dice.roll(4) == 0 ? dice.roll(count) : count - 1 - dice.roll(6)) }
            }
            keys[0] = isText ? .string("Adam") : .int(7)
            keys[isText ? count / 2 : count - 1] = isText ? .string("Яна") : .double(2.25)
            let order = try XCTUnwrap(LoomSortKeys.order(of: keys), "round \(round)")
            XCTAssertEqual(order, today(keys), "round \(round)")
            if round % 20 < 2 { XCTAssertTrue(try check(keys, "quick round \(round)")) }
        }
    }

    func testOnlyCharactersThatNormalizationLeavesAloneTakeTheQuickWay() {
        var accepted = 0
        for value in UInt32(0x80) ... 0x10ffff {
            guard let scalar = Unicode.Scalar(value), LoomSortKeys.isComposed(String(scalar)) else { continue }
            accepted += 1
            XCTAssertEqual(scalar.properties.canonicalCombiningClass, .notReordered, String(value, radix: 16))
            XCTAssertTrue(String(scalar).precomposedStringWithCanonicalMapping.unicodeScalars.elementsEqual([scalar]), String(value, radix: 16))
            for first in ["a", "и", "é", "你"] {
                let pair = first + String(scalar)
                XCTAssertTrue(pair.precomposedStringWithCanonicalMapping.unicodeScalars.elementsEqual(pair.unicodeScalars), String(value, radix: 16))
            }
        }
        XCTAssertGreaterThan(accepted, 25_000)
        for title in ["❤️ Семья", "⭐️ Новости", "✅ Работа", "⚡️ Срочно", "👨‍👩‍👧 Дом", "🇩🇪 Berlin", "Қала", "Đà Nẵng", "𝓛𝓸𝓿𝓮", "«Мир» — чат"] { XCTAssertTrue(LoomSortKeys.isComposed(title), title) }
        for title in ["1️⃣ План", "и\u{306}", "Αθήνα", "سلام", "\u{212b}", "\u{2126}", "\u{2329}", "\u{2adc}", "\u{2000}", "\u{483}"] { XCTAssertFalse(LoomSortKeys.isComposed(title), title) }
    }

    func testOrderedListsAreOnlyLookedThrough() {
        let names = (0 ..< 80).map { Value.string("Имя \(100 + $0)") }
        XCTAssertEqual(LoomSortKeys.order(of: names), Array(0 ..< 80))
        XCTAssertEqual(LoomSortKeys.order(of: Array(repeating: .string("Имя"), count: 80)), Array(0 ..< 80))
        XCTAssertEqual(LoomSortKeys.order(of: names + [.string("Имя 100"), .string("Аня")]), [81, 0, 80] + Array(1 ..< 80))
        XCTAssertNil(LoomSortKeys.order(of: names + [.string("Аня"), .int(1)]))
    }

    func testADescendingListKeepsEqualRowsInTheirPlaces() {
        let expected = (0 ..< 40).reversed().flatMap { [$0 * 2, $0 * 2 + 1] }
        XCTAssertEqual(LoomSortKeys.order(of: (0 ..< 80).map { .string("Имя \(200 - $0 / 2)") }), expected)
        XCTAssertEqual(LoomSortKeys.order(of: (0 ..< 80).map { .double(Double(200 - $0 / 2) + 0.5) }), expected)
    }

    func testListsAboveTheCollectionLimitAreLeftToTodaysCode() {
        XCTAssertNil(LoomSortKeys.order(of: Array(repeating: .string("Имя"), count: VM.collectionLimit + 1)))
        XCTAssertNotNil(LoomSortKeys.order(of: Array(repeating: .double(0.5), count: VM.collectionLimit)))
    }

    func testOneSharedLongNameIsNotCopiedForEveryRow() {
        let long = "Ж" + String(repeating: "name ", count: 200_000)
        let keys = (0 ..< 5_000).map { Value.string($0 % 2 == 0 ? long : "Ж\($0)") }
        let started = Date()
        XCTAssertNil(LoomSortKeys.order(of: Array(keys.prefix(40))))
        XCTAssertNil(LoomSortKeys.order(of: keys))
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
    }

    func testARowThatChangesAfterAQuickSortFindsItsPlace() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state rows = []
        VStack { for row in sortBy(rows, row => row.name) key row.id { Text(row.name) } }
        """), trust: .app)
        func names(_ element: Element) -> [String] { (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(names) }
        func row(_ id: Int, _ name: String) -> Value { .record(["id": .int(id), "name": .string(name)]) }
        var rows = (0 ..< 40).map { row($0, "Имя \(100 - $0)") }
        runtime.set("rows", .list(rows))
        _ = runtime.flush()
        for (place, name) in [(3, "Аня"), (20, "Яна"), (39, "Имя 80"), (0, "Zoe")] {
            rows[place] = row(place, name)
            XCTAssertTrue(runtime.applyListOps("rows", [.update(key: .int(place), record: rows[place], at: place)]))
            _ = runtime.flush()
            let shown = names(runtime.root)
            let expected = rows.compactMap { value -> String? in if case let .record(row) = value { return row["name"]?.asString } else { return nil } }
            XCTAssertEqual(shown.count, 40)
            XCTAssertEqual(shown, expected.sorted())
        }
    }

    func testMixedKeysIntegersAndPlainNamesAreLeftToTodaysCode() {
        XCTAssertNil(LoomSortKeys.order(of: (0 ..< 200).map(Value.int)))
        XCTAssertNil(LoomSortKeys.order(of: (0 ..< 200).map { .string("name \($0)") }))
        XCTAssertNil(LoomSortKeys.order(of: (0 ..< 40).map { $0 == 21 ? .int(3) : .string("Имя \($0)") }))
        XCTAssertNil(LoomSortKeys.order(of: (0 ..< 40).map { $0 == 20 ? .null : .double(Double($0)) }))
        for place in [1, 21, 39] {
            let ordered = (0 ..< 40).map { Value.double($0 == place ? .nan : Double($0)) }, mixed = (0 ..< 40).map { Value.double($0 == place ? .nan : Double($0 * 7 % 40)) }
            XCTAssertEqual(LoomSortKeys.order(of: ordered) ?? today(ordered), today(ordered))
            XCTAssertNil(LoomSortKeys.order(of: mixed))
        }
    }
}
