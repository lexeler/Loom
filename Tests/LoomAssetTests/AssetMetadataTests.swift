import Foundation
import LoomAssetCore
import LoomAssetWire
import XCTest

final class AssetMetadataTests: XCTestCase {
    private struct Example: Codable, Equatable {
        let bytes: Data
        let date: Date
        let url: URL
        let extent: CGRect
        let index: [String: Set<Int>]
        let optional: [Int?]
    }

    func testMetadataMatchesJSONCodableTypes() throws {
        let expected = Example(bytes: Data((0...255).map(UInt8.init)), date: Date(timeIntervalSinceReferenceDate: -10.125),
                               url: URL(fileURLWithPath: "/some/path"), extent: CGRect(x: -8.25, y: 42, width: 320, height: 640),
                               index: ["one": [Int.min, Int.max], "two": [2]], optional: [nil, 1, nil])
        let json = try JSONEncoder().encode(expected)
        let limits = LoomAssetValuePayload.Limits.pluginMetadata
        let value = try LoomAssetJSONParser.parse(json, limits: limits, requiresRecord: false)
        let flat = try LoomAssetValuePayload.encode(value, limits: limits)
        let decoded = try LoomAssetValuePayload.decode(flat, limits: limits)
        XCTAssertEqual(try LoomAssetMetadataDecoder.decode(Example.self, from: decoded), expected)
    }

    func testRejectsInvalidScalarAndBase64Fields() {
        for text in ["AAA", "====", "AA=A", "AAAA====", "AA\nA", "AA_Z", "Z☃=", "AB==", "AAB="] {
            XCTAssertThrowsError(try LoomAssetMetadataDecoder.decode(Data.self, from: .string(text)), text)
        }
        for value: LoomAssetValue in [.int(256), .int(-1), .double(0.5), .double(.infinity), .bool(true), .string("1")] {
            XCTAssertThrowsError(try LoomAssetMetadataDecoder.decode(UInt8.self, from: value))
        }
    }

    private struct Entry: Codable, Equatable {
        struct Part: Codable, Equatable { let sizes: [Int8], name: String? }
        let id: Int, title: String, weight: Double, isOn: Bool, ratio: Float
        let parts: [Part]
        let note: String?, count: Int?, scale: Double?, isNew: Bool?
    }

    func testPlainAndOptionalFieldsMatchJSONCodable() throws {
        let full = Entry(id: .min, title: "é 🐈", weight: 2, isOn: true, ratio: 0.5, parts: [.init(sizes: [-128, 127], name: ""), .init(sizes: [], name: nil)],
                         note: "", count: 0, scale: -0.25, isNew: false)
        let empty = Entry(id: 1, title: "", weight: 0.5, isOn: false, ratio: 3, parts: [], note: nil, count: nil, scale: nil, isNew: nil)
        let value = try LoomAssetJSONParser.parse(JSONEncoder().encode([full, empty]), limits: .json, requiresRecord: false)
        XCTAssertEqual(try LoomAssetMetadataDecoder.decode([Entry].self, from: value), [full, empty])

        guard case let .list(entries) = value, case var .record(fields) = entries[1] else { return XCTFail("Not a list of records") }
        for name in ["note", "count", "scale", "isNew"] { fields[name] = .null }
        XCTAssertEqual(try LoomAssetMetadataDecoder.decode(Entry.self, from: .record(fields)), empty)
    }

    func testErrorsNameTheWholePath() throws {
        let part: LoomAssetValue = .record(["sizes": .list([.int(1), .int(128)])])
        let fields: [String: LoomAssetValue] = ["id": .int(1), "title": .string(""), "weight": .int(1), "isOn": .bool(true), "ratio": .int(1), "parts": .list([])]
        let wrong: [(String, LoomAssetValue, [String])] = [
            ("id", .double(0.5), ["id"]), ("title", .int(1), ["title"]), ("weight", .string("1"), ["weight"]), ("isOn", .int(1), ["isOn"]),
            ("ratio", .double(1e300), ["ratio"]), ("id", .null, ["id"]), ("note", .int(1), ["note"]), ("count", .bool(true), ["count"]),
            ("parts", .int(1), ["parts"]), ("parts", .list([.record(["sizes": .list([])]), part]), ["parts", "1", "sizes", "1"])
        ]
        for (name, value, path) in wrong {
            let entry: LoomAssetValue = .record(fields.merging([name: value]) { $1 })
            XCTAssertThrowsError(try LoomAssetMetadataDecoder.decode([Entry].self, from: .list([.record(fields), entry]))) { error in
                guard case let DecodingError.dataCorrupted(context) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(context.codingPath.map(\.stringValue), ["1"] + path, name)
                XCTAssertEqual(context.codingPath.map(\.intValue), (["1"] + path).map { Int($0) }, name)
            }
        }
        for name in fields.keys {
            XCTAssertThrowsError(try LoomAssetMetadataDecoder.decode([Entry].self, from: .list([.record(fields.filter { $0.key != name })]))) { error in
                guard case let DecodingError.keyNotFound(key, context) = error else { return XCTFail("\(error)") }
                XCTAssertEqual(key.stringValue, name)
                XCTAssertEqual(context.codingPath.map(\.stringValue), ["0"])
            }
        }
    }

    private struct Reader: Decodable {
        let decoder: Decoder

        init(from decoder: Decoder) throws { self.decoder = decoder }
    }

    private enum Name: String, CodingKey { case list, text }

    func testAFailedReadKeepsItsPlaceInTheList() throws {
        var list = try LoomAssetMetadataDecoder.decode(Reader.self, from: .list([.string("a"), .int(7), .null])).decoder.unkeyedContainer()
        XCTAssertNil(try? list.decode(Int.self))
        XCTAssertNil(try? list.decode(Bool.self))
        XCTAssertNil(try? list.decode([Int].self))
        XCTAssertEqual(list.currentIndex, 0)
        XCTAssertEqual(try list.decode(String.self), "a")
        XCTAssertNil(try? list.decode(String.self))
        XCTAssertEqual(try list.decode(Int.self), 7)
        XCTAssertNil(try? list.decode(Int.self))
        XCTAssertEqual(list.currentIndex, 2)
        XCTAssertTrue(try list.decodeNil())
        XCTAssertTrue(list.isAtEnd)
        XCTAssertThrowsError(try list.decode(Int.self)) { XCTAssertEqual(path(of: $0), []) }
        XCTAssertThrowsError(try list.decode([Int].self))
        XCTAssertThrowsError(try list.decodeNil())
        XCTAssertEqual(list.currentIndex, 3)
    }

    func testSuperDecodersReadTheirOwnValue() throws {
        let value: LoomAssetValue = .record(["super": .int(5), "text": .string("x"), "list": .list([.string("y"), .string("z")])])
        let fields = try LoomAssetMetadataDecoder.decode(Reader.self, from: value).decoder.container(keyedBy: Name.self)
        XCTAssertEqual(try Int(from: fields.superDecoder()), 5)
        XCTAssertEqual(try String(from: fields.superDecoder(forKey: .text)), "x")
        var list = try fields.nestedUnkeyedContainer(forKey: .list)
        XCTAssertEqual(try String(from: list.superDecoder()), "y")
        XCTAssertThrowsError(try Int(from: list.superDecoder())) {
            XCTAssertEqual(path(of: $0), [#"Name(stringValue: "list", intValue: nil)"#, #"EntryKey(stringValue: "1", intValue: 1)"#])
        }
        XCTAssertTrue(list.isAtEnd)
        XCTAssertThrowsError(try Bool(from: fields.superDecoder())) { XCTAssertEqual(path(of: $0), [#"EntryKey(stringValue: "super", intValue: nil)"#]) }
    }

    private func path(of error: Error) -> [String]? {
        guard case let DecodingError.dataCorrupted(context) = error, context.debugDescription == "Invalid metadata value" else { return nil }
        return context.codingPath.map { "\($0)" }
    }

    func testCheckoutLocalizationProducesAFlatStringTable() throws {
        let strings = ["title": "Café", "action": "Open"]
        let text = "\u{feff}\"title\" = \"Café\";\n\"action\" = \"Open\";"
        let input = try XCTUnwrap(text.data(using: .utf16BigEndian))
        let reply = try LoomAssetProcessor.localization(input)
        let values = try LoomAssetValuePayload.decode(reply, limits: .storeRegistry)
        XCTAssertEqual(try LoomAssetMetadataDecoder.decode([String: String].self, from: values), strings)

        let nested = try PropertyListSerialization.data(fromPropertyList: ["title": ["Café"]], format: .binary, options: 0)
        XCTAssertThrowsError(try LoomAssetProcessor.localization(nested))
        for size in 0..<input.count {
            _ = try? LoomAssetProcessor.localization(input.prefix(size))
        }
    }

    func testMutatedInputAndReplyStayWithinMetadataLimits() throws {
        let limits = LoomAssetValuePayload.Limits.pluginMetadata
        let input = Data(#"{"format":1,"entries":[{"id":"test.entry","payload":"AAEC"}]}"#.utf8)
        let value = try LoomAssetJSONParser.parse(input, limits: limits, requiresRecord: false)
        let reply = try LoomAssetValuePayload.encode(value, limits: limits)
        for data in [input, reply] {
            for index in data.indices {
                for byte: UInt8 in [0, 0x22, 0x7f, 0xff] {
                    var mutation = data
                    mutation[index] = byte
                    if data == input {
                        _ = try? LoomAssetJSONParser.parse(mutation, limits: limits, requiresRecord: false)
                    } else {
                        _ = try? LoomAssetValuePayload.decode(mutation, limits: limits)
                    }
                }
            }
        }
    }
}
