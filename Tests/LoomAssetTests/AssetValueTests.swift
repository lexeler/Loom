import Foundation
import LoomAssetCore
import LoomAssetWire
import XCTest

final class AssetValueTests: XCTestCase {
    func testUTF16InputCannotHideDuplicateKeys() throws {
        let text = "{\"x\":\"\u{0122}\",\"a\":1,\"a\":2,\"y\":\"\u{0122}\"}"
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let data = try XCTUnwrap(text.data(using: encoding))
            XCTAssertThrowsError(try LoomAssetJSONParser.parse(data, limits: .json, requiresRecord: false, uniqueKeys: true))
        }
    }

    func testMetadataParserRejectsDuplicateKeysLikeTheAppReader() throws {
        let limits = LoomAssetValuePayload.Limits.pluginMetadata
        for text in [#"{"a":1,"a":2}"#, #"{"a":1,"\u0061":2}"#, #"{"x":{"b":[],"b":null}}"#, #"[{"k":1,"k":1}]"#, #"{"a":[}"#] {
            XCTAssertThrowsError(try LoomAssetJSONParser.parse(Data(text.utf8), limits: limits, requiresRecord: false, uniqueKeys: true), text)
        }
        XCTAssertNoThrow(try LoomAssetJSONParser.parse(Data(#"{"a":1,"a":2}"#.utf8), limits: limits, requiresRecord: false))
        let nested = try LoomAssetJSONParser.parse(Data(#"{"a":{"a":"\"}"},"b":[{"a":1},{"a":2}]}"#.utf8), limits: limits, requiresRecord: false, uniqueKeys: true)
        XCTAssertEqual(nested, .record(["a": .record(["a": .string("\"}")]), "b": .list([.record(["a": .int(1)]), .record(["a": .int(2)])])]))
    }

    func testWidgetJSONGoldenAndNonzeroStartReply() throws {
        let input = Data(#"{"title":"Hi 🐈","n":3,"options":[true,null,2.5,{"":false}]}"#.utf8)
        let expected: LoomAssetValue = .record([
            "title": .string("Hi 🐈"),
            "n": .int(3),
            "options": .list([.bool(true), .null, .double(2.5), .record(["": .bool(false)])])
        ])
        let value = try LoomAssetJSONParser.parse(input, limits: .widgetState, requiresRecord: true)
        XCTAssertEqual(value, expected)
        let reply = try LoomAssetValuePayload.encode(value, limits: .widgetState)
        let sliced = (Data([4, 5, 6]) + reply + Data([7])).dropFirst(3).dropLast()
        XCTAssertEqual(try LoomAssetValuePayload.decode(sliced, limits: .widgetState), expected)
        XCTAssertEqual(try LoomAssetValuePayload.encode(expected, limits: .widgetState), reply)
    }

    func testEveryKindOfValueInsideListsAndRecords() throws {
        let kinds: [(String, LoomAssetValue)] = [
            ("null", .null), ("true", .bool(true)), ("false", .bool(false)), ("1", .int(1)), ("0", .int(0)), ("0.5", .double(0.5)),
            ("\"1\"", .string("1")), ("\"\"", .string("")), ("[]", .list([])), ("{}", .record([:])),
            ("[[],{}]", .list([.list([]), .record([:])])), (#"{"a":{"b":[null]}}"#, .record(["a": .record(["b": .list([.null])])]))
        ]
        for (text, value) in kinds {
            for (other, second) in kinds {
                let input = Data(#"{"list":[\#(text),\#(other)],"record":{"x":\#(other),"y":\#(text)}}"#.utf8)
                XCTAssertEqual(try LoomAssetJSONParser.parse(input, limits: .json, requiresRecord: true),
                               .record(["list": .list([value, second]), "record": .record(["x": second, "y": value])]), "\(text) \(other)")
            }
            XCTAssertEqual(try LoomAssetJSONParser.parse(Data(text.utf8), limits: .json, requiresRecord: false), value)
        }
    }

    func testWholeNumbersBecomeIntegersOnEveryPlatform() throws {
        let input = Data("[1.0,-0.0,1e2,1e15,1e16,2.5,9223372036854775807,-9223372036854775808,18446744073709551615]".utf8)
        XCTAssertEqual(try LoomAssetJSONParser.parse(input, limits: .json, requiresRecord: false), .list([
            .int(1), .int(0), .int(100), .int(1_000_000_000_000_000), .double(1e16), .double(2.5), .int(.max), .int(.min), .double(18_446_744_073_709_551_616)
        ]))
    }

    func testReplyLayoutAndEveryDamagedWord() throws {
        let value: LoomAssetValue = .record(["b": .list([.int(-2), .string("é")]), "a": .double(1.5), "c": .null])
        let header: [UInt32] = [0x3156_414c, 6, 5, 5]
        let nodes: [UInt32] = [4, 0, 0, 0, 0x3ff8_0000, 3, 0, 0, 0xffff_fffe, 0xffff_ffff, 5, 0, 2, 0, 0, 6, 0, 2, 0, 0, 0, 0, 0, 0, 0, 7, 2, 3, 0, 0]
        let edges: [UInt32] = [1, 0, 0, 2, 0, 0, 0, 2, 1, 3, 3, 1, 4, 4, 1]
        let words = header + nodes + edges
        func reply(_ words: [UInt32], _ text: [UInt8]) -> Data {
            Data([7]) + words.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } } + text
        }
        let text = Array("éabc".utf8)
        XCTAssertEqual(try LoomAssetValuePayload.encode(value, limits: .json), reply(words, text).dropFirst())
        XCTAssertEqual(try LoomAssetValuePayload.decode(reply(words, text).dropFirst(), limits: .json), value)
        let free = [7, 8, 12, 13, 24]
        for index in words.indices where !free.contains(index) {
            var damaged = words
            damaged[index] ^= 1
            XCTAssertThrowsError(try LoomAssetValuePayload.decode(reply(damaged, text).dropFirst(), limits: .json), "word \(index)")
        }
        for index in 0..<2 {
            var damaged = text
            damaged[index] = 0xff
            XCTAssertThrowsError(try LoomAssetValuePayload.decode(reply(words, damaged).dropFirst(), limits: .json), "byte \(index)")
        }
        let unused = reply([0x3156_414c, 2, 0, 0] + [UInt32](repeating: 0, count: 10), [])
        XCTAssertThrowsError(try LoomAssetValuePayload.decode(unused.dropFirst(), limits: .json))
    }

    func testReaderRejectsAliasExpansionAndTrailingBytes() throws {
        let reply = try LoomAssetValuePayload.encode(.list([.int(1), .int(2)]), limits: .json)
        var alias = reply
        let secondEdge = 16 + 3 * 20 + 12
        alias[secondEdge] = 0
        XCTAssertThrowsError(try LoomAssetValuePayload.decode(alias, limits: .json))
        XCTAssertThrowsError(try LoomAssetValuePayload.decode(reply + Data([0]), limits: .json))
        XCTAssertThrowsError(try LoomAssetValuePayload.encode(.double(.nan), limits: .json))
        for length in 0..<reply.count {
            XCTAssertThrowsError(try LoomAssetValuePayload.decode(reply.prefix(length), limits: .json))
        }
    }

    func testParserEnforcesRoleAndDepthLimits() throws {
        let list = Data("[1]".utf8)
        XCTAssertThrowsError(try LoomAssetJSONParser.parse(list, limits: .widgetState, requiresRecord: true))
        XCTAssertEqual(try LoomAssetJSONParser.parse(list, limits: .json, requiresRecord: false), .list([.int(1)]))
        let deep = Data(("{\"x\":" + String(repeating: "[", count: 32) + "0" + String(repeating: "]", count: 32) + "}").utf8)
        XCTAssertThrowsError(try LoomAssetJSONParser.parse(deep, limits: .widgetState, requiresRecord: true))
        XCTAssertThrowsError(try LoomAssetJSONParser.parse(Data([0xff]), limits: .json, requiresRecord: false))
    }

    func testIndependentJSONAndFlatReplyMutationFuzz() throws {
        let json = Data(#"{"a":["🌦️",0,0.5,true,null],"nested":{"one":[2,3],"two":[]}}"#.utf8)
        let value = try LoomAssetJSONParser.parse(json, limits: .json, requiresRecord: false)
        let reply = try LoomAssetValuePayload.encode(value, limits: .json)
        var seed: UInt64 = 0x251f_e9dc_b722_783a
        for index in 0..<8192 {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            if let parsed = try? LoomAssetJSONParser.parse(mutate(json, seed: seed, mode: index % 3), limits: .json, requiresRecord: false) {
                let payload = try LoomAssetValuePayload.encode(parsed, limits: .json)
                XCTAssertEqual(try LoomAssetValuePayload.decode(payload, limits: .json), parsed)
            }
            if let parsed = try? LoomAssetValuePayload.decode(mutate(reply, seed: seed, mode: index % 3), limits: .json) {
                let payload = try LoomAssetValuePayload.encode(parsed, limits: .json)
                XCTAssertEqual(try LoomAssetValuePayload.decode(payload, limits: .json), parsed)
            }
        }
    }

    func testLegacyStoreReadersNormalizeToFlatValues() throws {
        let legacy = Data("LST1".utf8) + Data([2, 1, 97, 3, 1, 1, 98, 6, 1, 2])
        let sliced = (Data([1, 2, 3]) + legacy).dropFirst(3)
        let value = try LoomAssetLegacyStoreParser.parse(sliced, blob: true, limits: .storeBlob)
        XCTAssertEqual(value, .record(["a": .int(-1), "b": .list([.bool(true)])]))
        XCTAssertEqual(try LoomAssetValuePayload.decode(LoomAssetValuePayload.encode(value, limits: .storeBlob), limits: .storeBlob), value)
        let registry = Data([6, 1, 6, 2, 5, 2, 105, 100, 3, 0])
        XCTAssertEqual(try LoomAssetLegacyStoreParser.parse(registry, blob: false, limits: .storeRegistry), .list([.list([.string("id"), .int(0)])]))
        for length in 0..<sliced.count {
            XCTAssertThrowsError(try LoomAssetLegacyStoreParser.parse(sliced.prefix(length), blob: true, limits: .storeBlob))
        }
        var seed: UInt64 = 0x9e37_79b9_7f4a_7c15
        for iteration in 0..<8192 {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            let input = mutate(legacy, seed: seed, mode: iteration % 3)
            if let value = try? LoomAssetLegacyStoreParser.parse(input, blob: true, limits: .storeBlob) {
                let reply = try LoomAssetValuePayload.encode(value, limits: .storeBlob)
                XCTAssertEqual(try LoomAssetValuePayload.decode(reply, limits: .storeBlob), value)
            }
        }
    }

    func testStringsKeepALeadingByteOrderMark() throws {
        let marked: LoomAssetValue = .record(["a": .int(1), "\u{feff}a": .string("\u{feff}hello")])
        XCTAssertEqual(try LoomAssetValuePayload.decode(LoomAssetValuePayload.encode(marked, limits: .json), limits: .json), marked)
        let stored = Data([5, 5, 0xef, 0xbb, 0xbf, 104, 105])
        XCTAssertEqual(try LoomAssetLegacyStoreParser.parse(stored, blob: false, limits: .storeRegistry), .string("\u{feff}hi"))
        for bytes: [UInt8] in [[0xff], [0xf0, 0x9f, 0x98], [0xed, 0xa0, 0x80], [0xef, 0xbb, 0xbf, 0x80]] {
            let invalid = Data([5, UInt8(bytes.count)] + bytes)
            XCTAssertThrowsError(try LoomAssetLegacyStoreParser.parse(invalid, blob: false, limits: .storeRegistry))
        }
    }

    func testFractionsKeepEveryDigit() throws {
        let numbers = [0.1 + 0.2, 0.8414709848078965, 55.755826000000006, -122.41941550000001, 0.9999999999999999]
        let input = try JSONEncoder().encode(numbers)
        XCTAssertEqual(try LoomAssetJSONParser.parse(input, limits: .json, requiresRecord: false),
                       .list(numbers.map(LoomAssetValue.double)))
    }

    func testStoreBlobHoldsSeveralLongLists() throws {
        let list = Data([6, 0xe0, 0xd4, 3]) + Data(count: 60_000)
        let blob = Data("LST1".utf8) + Data([2, 1, 97]) + list + Data([1, 98]) + list
        let nulls = LoomAssetValue.list(Array(repeating: .null, count: 60_000))
        let value = try LoomAssetLegacyStoreParser.parse(blob, blob: true, limits: .storeBlob)
        XCTAssertEqual(value, .record(["a": nulls, "b": nulls]))
        let reply = try LoomAssetValuePayload.encode(value, limits: .storeBlob)
        XCTAssertEqual(try LoomAssetValuePayload.decode(reply, limits: .storeBlob), value)
        let operation = LoomAssetServiceInterface.Operation.storeBlob
        XCTAssertLessThanOrEqual(reply.count, operation.replyBytes(forInput: blob.count))
        XCTAssertEqual(operation.replyBytes(forInput: operation.maxInputBytes), operation.maxReplyBytes)
        let ordinary = 200_000
        XCTAssertLessThanOrEqual(LoomAssetServiceInterface.maxRequests * (ordinary + operation.replyBytes(forInput: ordinary)),
                                 LoomAssetServiceInterface.maxPendingBytes)
    }

    private func mutate(_ source: Data, seed: UInt64, mode: Int) -> Data {
        var bytes = Data([7, 8, 9]) + source
        let position = 3 + Int(seed % UInt64(source.count))
        switch mode {
        case 0: bytes[position] ^= UInt8(truncatingIfNeeded: seed >> 32)
        case 1: bytes.removeSubrange(position..<bytes.count)
        default: bytes.insert(UInt8(truncatingIfNeeded: seed >> 32), at: position)
        }
        return bytes.dropFirst(3)
    }

    func testParserAcceptsTrailingCommasFirstDuplicateKeyAndLeadingByteOrderMark() throws {
        let accepted: [(String, LoomAssetValue)] = [
            ("[1,]", .list([.int(1)])),
            ("[1, ]", .list([.int(1)])),
            ("[1 ,]", .list([.int(1)])),
            ("[1,\n]\n", .list([.int(1)])),
            ("[1,2,]", .list([.int(1), .int(2)])),
            ("[[1,],{\"a\":[2,]}]", .list([.list([.int(1)]), .record(["a": .list([.int(2)])])])),
            (#"{"a":1,}"#, .record(["a": .int(1)])),
            (#"{"a":1, }"#, .record(["a": .int(1)])),
            (#"{"a":1 , }"#, .record(["a": .int(1)])),
            (#"{"a":{"b":[1,],},}"#, .record(["a": .record(["b": .list([.int(1)])])]))
        ]
        for (text, value) in accepted {
            XCTAssertEqual(try LoomAssetJSONParser.parse(Data(text.utf8), limits: .json, requiresRecord: false), value, text)
        }
        for text in ["[,]", "[ , ]", "[1,,]", "[1,,2]", "{,}", "{ , }", #"{"a":1,,}"#, #"{"a":1,,"b":2}"#] {
            XCTAssertThrowsError(try LoomAssetJSONParser.parse(Data(text.utf8), limits: .json, requiresRecord: false), text)
        }
        XCTAssertEqual(try LoomAssetJSONParser.parse(Data(#"{"a":1,}"#.utf8), limits: .widgetState, requiresRecord: true), .record(["a": .int(1)]))

        XCTAssertEqual(try LoomAssetJSONParser.parse(Data(#"{"a":1,"a":2}"#.utf8), limits: .json, requiresRecord: false), .record(["a": .int(1)]))
        XCTAssertEqual(try LoomAssetJSONParser.parse(Data(#"{"a":1,"b":0,"\u0061":2,"a":3}"#.utf8), limits: .json, requiresRecord: false),
                       .record(["a": .int(1), "b": .int(0)]))
        XCTAssertEqual(try LoomAssetJSONParser.parse(Data(#"[{"k":"first","k":"second"}]"#.utf8), limits: .json, requiresRecord: false),
                       .list([.record(["k": .string("first")])]))
        XCTAssertThrowsError(try LoomAssetJSONParser.parse(Data(#"{"a":1,"a":2}"#.utf8), limits: .json, requiresRecord: false, uniqueKeys: true))

        let mark = Data([0xEF, 0xBB, 0xBF])
        XCTAssertEqual(try LoomAssetJSONParser.parse(mark + Data("[1]".utf8), limits: .json, requiresRecord: false), .list([.int(1)]))
        XCTAssertEqual(try LoomAssetJSONParser.parse(mark + Data(#" {"a":1} "#.utf8), limits: .widgetState, requiresRecord: true), .record(["a": .int(1)]))
        XCTAssertThrowsError(try LoomAssetJSONParser.parse(mark + mark + Data("[1]".utf8), limits: .json, requiresRecord: false))
        XCTAssertThrowsError(try LoomAssetJSONParser.parse(Data(" ".utf8) + mark + Data("[1]".utf8), limits: .json, requiresRecord: false))
        XCTAssertThrowsError(try LoomAssetJSONParser.parse(mark, limits: .json, requiresRecord: false))
    }
}
