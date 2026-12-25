import Foundation
import LoomGame
@testable import LoomTiledImport
import XCTest

final class TiledCellListTests: XCTestCase {
    private let cells: [UInt32] = (0..<100).map { (index: UInt32) in index % 7 == 0 ? .max - index : index * 977 }
    private let encodings: [String.Encoding] = [.utf16LittleEndian, .utf16BigEndian, .utf32LittleEndian, .utf32BigEndian]

    private func list(_ cells: [UInt32], _ separator: String = ",") -> String {
        "[" + cells.map(String.init).joined(separator: separator) + "]"
    }

    private func map(_ data: String, key: String = "\"data\":", width: Int = 10, height: Int = 10, layer: String = "", more: String = "") -> String {
        """
        {"width":\(width),"height":\(height),"tilewidth":16,"tileheight":16,"layers":[{"type":"tilelayer",\(key)\(data)\(layer)}]\(more)}
        """
    }

    private func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\"data\"", with: "\"d\\u0061ta\"")
    }

    private func isWholeText(_ text: String) -> Bool {
        TiledCellLists(Data(text.utf8)).text == Data(text.utf8)
    }

    private func assertSame(_ first: Data, _ second: Data, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        switch (Result { try LoomTiled.parse(first) }, Result { try LoomTiled.parse(second) }) {
        case let (.success(map), .success(other)): XCTAssertEqual(map, other, message, file: file, line: line)
        case let (.failure(error), .failure(other)): XCTAssertEqual("\(error)", "\(other)", message, file: file, line: line)
        case let (map, other): XCTFail("\(message): \(map) and \(other)", file: file, line: line)
        }
    }

    private func assertSame(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        assertSame(Data(text.utf8), Data(escaped(text).utf8), text, file: file, line: line)
    }

    func testPlainListsLeaveTheTextAndKeepTheirCells() throws {
        for separator in [",", ", ", " ,\t", ",\n            ", ",\r\n"] {
            for key in ["\"data\":", "\"data\": ", "\"data\"\n:\t\r\n"] {
                let text = map(list(cells, separator), key: key)
                XCTAssertLessThan(TiledCellLists(Data(text.utf8)).text.count, 180)
                XCTAssertEqual(try LoomTiled.parse(text).layers.map(\.gids), [cells])
                assertSame(text)
            }
        }
    }

    func testListOfSixtyFourBytesIsFoundAtEveryPosition() throws {
        let short = [UInt32](repeating: 1, count: 31) + [12]
        for padding in 0..<130 {
            let text = map(list(short), width: 8, height: 4, layer: ",\"name\":\"\"", more: "").replacingOccurrences(of: "{\"width\"", with: "{\"note\":\"\(String(repeating: "x", count: padding))\",\"width\"")
            XCTAssertFalse(isWholeText(text), "\(padding)")
            XCTAssertEqual(try LoomTiled.parse(text).layers.map(\.gids), [short])
        }
    }

    func testUnusualCellsGoThroughTheWholeText() {
        let front = list(Array(cells[..<50])).dropLast(), back = list(Array(cells[51...])).dropFirst()
        for cell in ["1.0", "1e3", "-0", "-1", "1.5", "01", "00", "4294967296", "10000000000", "18446744073709551617", "1e400", "null", "true", "\"7\"", "[7]", "{}", "", "1 2", "+1", "NaN"] {
            let text = map("\(front),\(cell),\(back)")
            XCTAssertTrue(isWholeText(text), cell)
            assertSame(text)
        }
        for data in ["[]", "[ ]", "[,\(back)", "\(front),]", String(back), String(front), "\(front)}", "\"\(front.dropFirst())\""] {
            let text = map(data)
            XCTAssertTrue(isWholeText(text), data)
            assertSame(text)
        }
    }

    func testWrongCountKeepsItsMessage() {
        for count in [1, 40, 99, 101, 200] {
            let text = map(list([UInt32](repeating: 7, count: count)))
            XCTAssertThrowsError(try LoomTiled.parse(text)) { XCTAssertEqual("\($0)", "tile layer data has \(count) cells, expected 100") }
            assertSame(text)
        }
    }

    func testKeyInOtherPlaces() {
        let data = list(cells), key = "\"data\":\(data)"
        let quoted = "\\\"data\\\":\(data)"
        for text in [
            map(data, more: ",\(key),\"tilesets\":[{\"firstgid\":1,\(key),\"tiles\":[{\"id\":0,\(key),\"properties\":{\(key)}}]}]"),
            map(data, layer: ",\"name\":\"\(quoted)\""),
            map(data, layer: ",\"x\\\"data\":\(data),\"data \":\(data),\"da ta\":\(data)"),
            map(data, layer: ",\"properties\":{\(key),\"a\":\(data)}"),
            map(data, layer: ",\"properties\":[{\"name\":\"data\",\(key)},{\"name\":\"collides\",\"value\":true}]"),
            map(data, layer: ",\"properties\":[{\"name\":\"collides\",\"value\":\(data)}]"),
            map(data, layer: ",\"chunks\":[{\(key),\"width\":10,\"height\":10}]"),
            map(data, layer: ",\"encoding\":\"base64\""),
            map(data, layer: ",\(key)"),
            map(data, layer: ",\"data\":\(list(cells.reversed()))"),
            map(data, layer: ",\"data\":\"text\""),
            map(data, layer: "},{\"type\":\"tilelayer\",\"data\":[]"),
            map("[\(data)]"), map("{\(key)}"), map("[{\(key)}]"),
            map(data, more: ",\"infinite\":true"),
            map(data, key: "\"da\\u0074a\":"), map(data, key: "\"dat\\u0061\":[\"a\"],\"data\":"),
            map(data, layer: "},{\"type\":\"objectgroup\",\(key),\"objects\":[{\"id\":1,\"name\":\"\(quoted)\",\"properties\":{\(key),\"b\":\"c\"}},{\(key)}]"),
            map(data, layer: "},{\"type\":\"group\",\(key),\"layers\":[{\"type\":\"tilelayer\",\(key)},{\"type\":\"imagelayer\",\(key)}]"),
        ] { assertSame(text) }
    }

    func testListsOfOtherKeysStayInTheText() {
        for (key, message) in [("layers", "layer must be an object"), ("tilesets", "map has 100 tilesets, limit 32")] {
            let text = "{\"width\":1,\"height\":1,\"tilewidth\":16,\"tileheight\":16,\"\(key)\":\(list(cells))}"
            XCTAssertTrue(isWholeText(text))
            XCTAssertThrowsError(try LoomTiled.parse(text)) { XCTAssertEqual("\($0)", message) }
        }
    }

    func testListsMayBeNullButNothingElse() throws {
        XCTAssertEqual(try LoomTiled.parse(map(list(cells), more: ",\"tilesets\":null")).tilesets, [])
        for value in ["1", "true", "\"[]\"", "{}"] {
            XCTAssertThrowsError(try LoomTiled.parse(map(list(cells), more: ",\"tilesets\":\(value)"))) { XCTAssertEqual("\($0)", "tilesets must be an array") }
        }
    }

    func testOtherEncodingsReadTheWholeText() throws {
        let text = map(list(cells), layer: ",\"name\":\"\u{6422}\u{7461}\u{2261}\u{3a}\"")
        assertSame(Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), Data([0xEF, 0xBB, 0xBF]) + Data(escaped(text).utf8), "UTF-8")
        for encoding in encodings {
            let data = try XCTUnwrap(text.data(using: encoding)), other = try XCTUnwrap(escaped(text).data(using: encoding))
            for mark in [Data(), try XCTUnwrap("\u{feff}".data(using: encoding))] {
                XCTAssertEqual(TiledCellLists(mark + data).text, mark + data)
                assertSame(mark + data, mark + other, "\(encoding)")
            }
        }
    }

    func testUTF16TextWithTheBytesOfAListIsNotChanged() throws {
        let bytes = Array("\"data\":[\(String(repeating: "1,", count: 63))1]".utf8)
        let units = stride(from: 0, to: bytes.count - 1, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }
        let name = String(decoding: units, as: UTF16.self)
        let text = map(list(cells), layer: ",\"name\":\"\(name)\"")
        let data = Data([0xFF, 0xFE]) + (try XCTUnwrap(text.data(using: .utf16LittleEndian)))
        XCTAssertEqual(TiledCellLists(data).text, data)
        XCTAssertEqual(try LoomTiled.parse(data).layers.map(\.name), [name])
    }

    func testCutFiles() {
        let text = map(list(cells), layer: ",\"name\":\"a\"", more: ",\"infinite\":false")
        for count in 0..<text.utf8.count { assertSame(String(text.prefix(count))) }
        XCTAssertNoThrow(try LoomTiled.parse(text))
    }

    func testRandomMapsMatchTheWholeText() throws {
        var state: UInt64 = 5
        func random(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 31) % UInt64(limit))
        }
        let odd = ["1.0", "-1", "1e2", "4294967296", "null", "01", "\"a\"", "[1]", "1,"]
        let separators = [",", ", ", ",\n  ", " , "]
        var changed = 0
        for _ in 0..<600 {
            let width = 1 + random(12), height = 1 + random(12)
            let layers = (0...random(3)).map { index -> String in
                let count = width * height + (random(20) == 0 ? 1 : 0), limit = [2, 300, 1 << 32][random(3)]
                var parts = (0..<count).map { _ in String(random(limit)) }
                if random(4) == 0 { parts[random(parts.count)] = odd[random(odd.count)] }
                return "{\"type\":\"tilelayer\",\"name\":\"\(index)\",\"data\":[" + parts.joined(separator: separators[random(4)]) + "]}"
            }
            let text = "{\"width\":\(width),\"height\":\(height),\"tilewidth\":8,\"tileheight\":8,\"layers\":[" + layers.joined(separator: ",") + "]}"
            changed += isWholeText(text) ? 0 : 1
            assertSame(text)
        }
        XCTAssertGreaterThan(changed, 300)
    }
}
