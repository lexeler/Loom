import XCTest
import LoomModelPayload
import LoomWireBytes
import Loom3D
@testable import LoomGLTF

final class GLTFReadingTests: XCTestCase {
    private func text(_ value: JValue) -> String {
        switch value {
        case .null: return "null"
        case let .bool(flag): return "\(flag)"
        case let .number(number): return String(number.bitPattern, radix: 16)
        case let .string(string): return "\"" + string.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ") + "\""
        case let .array(list): return "[" + list.map(text).joined(separator: ",") + "]"
        case let .object(fields): return "{" + fields.map { text(.string($0)) + ":" + text($1) }.sorted().joined(separator: ",") + "}"
        case .foundation:
            if let string = J.string(value) { return text(.string(string)) }
            if let number = J.number(value) { return text(.number(number)) }
            if let flag = J.bool(value) { return text(.bool(flag)) }
            if let list = J.array(value) { return text(.array(list)) }
            return J.object(value).map { text(.object($0)) } ?? "null"
        }
    }

    private func read(_ json: Data, depth: Int = 48) -> JObject? {
        var reader = GLTFJSONReader(json)
        return reader.root(depth: depth)
    }

    func testDirectReaderGivesTheValuesOfFoundation() throws {
        let numbers = ["0", "-0", "-0.0", "0e0", "7", "-12", "5126", "0.1", "-1.5E-3", "1e22", "1E+23", "1e-22", "9007199254740993", "4.9e-324",
                       "0.7071067690849304", "123456789012345678", "-12345678901234567890123", "0.12345678901234567891", "1.0000000000000000000e2"]
        let strings = ["", "bufferView", "node \\\"1\\\"", "a\\\\b\\/c\\b\\f\\n\\r\\t", "\\u0041\\u00e9\\ud83d\\ude00", "кость", "e\u{301}", "骨", "0.12345678901234567890"]
        let documents = [
            "{}", " { } ", "{\"a\":[],\"b\":{},\"c\":[true,false,null]}\r\n\t ",
            "{\"n\":[" + numbers.joined(separator: " , ") + "]}",
            "{" + strings.enumerated().map { "\"\($0)\($1)\" : \"\($1)\"" }.joined(separator: ",") + "}",
            "{\"a\":{\"b\":[{\"c\":[[1],[2,[3]]]},{\"c\":-4}]},\"d\":\"e\"}",
        ].map { Data($0.utf8) }
        let demo = DemoGLTF3D.glb()
        let chunk = demo[20 ..< 20 + Int(LoomWireBytes.word(demo, at: 12, as: UInt32.self))]
        for json in documents + [Data(chunk)] {
            let expected = JValue.foundation(try JSONSerialization.jsonObject(with: json))
            XCTAssertEqual(read(json).map { text(.object($0)) }, text(expected), String(decoding: json.prefix(80), as: UTF8.self))
        }
    }

    func testUnusualDocumentsStayWithFoundation() throws {
        let unusual = [
            "", "[]", "1", "{", "{\"a\":1,}", "{\"a\":[1,]}", "{\"a\" 1}", "{\"a\":1}x", "{\"a\":1,\"a\":2}",
            "{\"a\":01}", "{\"a\":1.}", "{\"a\":.5}", "{\"a\":+1}", "{\"a\":-}", "{\"a\":1e}", "{\"a\":1e999}", "{\"a\":-4498006.0887684858e326}", "{\"a\":nul}",
            "{\"a\":\"\\ud800\"}", "{\"a\":\"\\udc00\"}", "{\"a\":\"\\x\"}", "{\"a\":\"\\u12g4\"}", "{\"a\":\"\\ufeffb\"}", "{\"a\":\"\n\"}", "{\"a\":\"b",
        ]
        for json in unusual { XCTAssertNil(read(Data(json.utf8)), json) }
        XCTAssertNil(read(Data([0x7b, 0x22, 0xff, 0x22, 0x3a, 0x31, 0x7d])))
        XCTAssertNotNil(read(Data("{\"a\":[[1]]}".utf8), depth: 3))
        XCTAssertNil(read(Data("{\"a\":[[1]]}".utf8), depth: 2))

        var writer = GLTFWriter()
        writer.meshes = [["primitives": [["attributes": ["POSITION": writer.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3")]]]]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        let plain = writer.gltf()
        let repeated = Data("{\"extras\":1,\"extras\":1,".utf8) + plain.dropFirst()
        XCTAssertNil(read(repeated))
        XCTAssertEqual(try GLTFImporter.payload(from: repeated), try GLTFImporter.payload(from: plain))
        XCTAssertThrowsError(try GLTFImporter.payload(from: plain.dropLast())) {
            XCTAssertEqual($0 as? GLTFError, .malformed("JSON does not parse"))
        }
    }

    func testKeysAreComparedByTheirBytes() throws {
        let names = ["é", "e\u{301}", "кость", "骨", "a", "b", "aa", "B", "é1", "e\u{301}1", "\u{212a}", "K"]
        for count in [2, 8, 9, names.count] {
            let fields = names.prefix(count).enumerated().map { "\"\($1)\":\($0)" }.joined(separator: ",")
            let object = try XCTUnwrap(read(Data("{\(fields)}".utf8)), fields)
            XCTAssertEqual(names.map { J.index(object[$0]) }, names.indices.map { $0 < count ? $0 : nil })
            XCTAssertNil(read(Data("{\(fields),\"\(names[1])\":0}".utf8)))
        }
    }

    func testDeepDocumentsStayWithFoundation() throws {
        func nested(_ depth: Int) -> Data {
            Data("{\"asset\":1,\"extras\":\(String(repeating: "[", count: depth) + String(repeating: "]", count: depth))}".utf8)
        }
        XCTAssertNotNil(read(nested(100), depth: 1000))
        XCTAssertNil(read(nested(200), depth: 1000))
        XCTAssertEqual(J.index(try J.parse(nested(200), maxDepth: 1000)["asset"]), 1)
        XCTAssertThrowsError(try J.parse(nested(600), maxDepth: 1000)) { XCTAssertEqual($0 as? GLTFError, .malformed("JSON does not parse")) }
        XCTAssertThrowsError(try J.parse(nested(60), maxDepth: 48)) { XCTAssertEqual($0 as? GLTFError, .limitExceeded("JSON nesting is deeper than 48")) }
    }

    private func skinnedModel(stride: Int?, indexType: Int, lastHeight: Float = 1) throws -> Data {
        let positions: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0, 1, lastHeight, 0], uvs: [Float] = [0, 0, 1, 0, 0, 1, 1, 0.25]
        let joints: [UInt8] = [0, 1, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 1, 1, 0, 0], weights: [UInt8] = [255, 0, 0, 0, 200, 55, 0, 0, 55, 200, 0, 0, 0, 51, 0, 0]
        var writer = GLTFWriter()
        var fields: [(name: String, type: String, component: Int, bytes: [UInt8])] = []
        func bytes(_ values: [Float]) -> [UInt8] { values.flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: value.bitPattern >> ($0 * 8)) } } }
        fields.append(("POSITION", "VEC3", 5126, bytes(positions)))
        fields.append(("TEXCOORD_0", "VEC2", 5126, bytes(uvs)))
        fields.append(("JOINTS_0", "VEC4", 5121, joints))
        fields.append(("WEIGHTS_0", "VEC4", 5121, weights))
        var attributes: [String: Int] = [:]
        var shared = Data(count: (stride ?? 0) * 4), offset = 0
        for field in fields {
            let width = field.bytes.count / 4
            var accessor: [String: Any] = ["componentType": field.component, "count": 4, "type": field.type, "normalized": field.name == "WEIGHTS_0"]
            if let stride {
                for vertex in 0 ..< 4 { for byte in 0 ..< width { shared[vertex * stride + offset + byte] = field.bytes[vertex * width + byte] } }
                accessor["bufferView"] = 0
                accessor["byteOffset"] = offset
                offset += width
            } else {
                accessor["bufferView"] = writer.view(Data(field.bytes))
            }
            attributes[field.name] = writer.accessors.count
            writer.accessors.append(accessor)
        }
        if let stride {
            XCTAssertEqual(writer.view(shared), 0)
            writer.bufferViews[0]["byteStride"] = stride
        }
        let indices: Int
        switch indexType {
        case 5121: indices = writer.uint8([0, 1, 2, 2, 1, 3], type: "SCALAR")
        case 5123: indices = writer.uint16([0, 1, 2, 2, 1, 3], type: "SCALAR")
        default: indices = writer.uint32([0, 1, 2, 2, 1, 3], type: "SCALAR")
        }
        writer.meshes = [["primitives": [["attributes": attributes, "indices": indices]]]]
        writer.nodes = [["name": "hip", "children": [1]], ["name": "knee", "translation": [0, 1, 0]], ["mesh": 0, "skin": 0]]
        writer.skins = [["joints": [0, 1]]]
        writer.sceneNodes = [0, 2]
        return writer.glb()
    }

    func testVertexLayoutAndIndexTypeDoNotChangeTheModel() throws {
        let plain = try GLTFImporter.payload(from: skinnedModel(stride: nil, indexType: 5125))
        let mesh = try XCTUnwrap(plain.meshes.first)
        XCTAssertEqual(mesh.positions, [0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0])
        XCTAssertEqual(mesh.texcoords, [0, 1, 1, 1, 0, 0, 1, 0.75])
        XCTAssertEqual(mesh.indices, [0, 1, 2, 2, 1, 3])
        XCTAssertEqual(mesh.jointIndices, [0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
        XCTAssertEqual(mesh.jointWeights[12], 1)
        for stride in [28, 32, 44, 252] {
            for indexType in [5121, 5123, 5125] {
                XCTAssertEqual(try GLTFImporter.payload(from: skinnedModel(stride: stride, indexType: indexType)), plain, "\(stride) \(indexType)")
            }
        }
        for stride in [nil, 32] {
            for value in [Float.nan, .infinity, -.infinity] {
                XCTAssertThrowsError(try GLTFImporter.payload(from: skinnedModel(stride: stride, indexType: 5123, lastHeight: value))) {
                    XCTAssertEqual($0 as? GLTFError, .malformed("mesh 0 primitive 0 POSITION has non-finite values"))
                }
            }
        }
    }

    func testTracksOnOneClockKeepTheirOwnKeys() throws {
        var writer = GLTFWriter()
        let position = writer.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3")
        writer.meshes = [["primitives": [["attributes": ["POSITION": position]]]]]
        writer.nodes = Array(repeating: ["mesh": 0], count: 5)
        writer.sceneNodes = Array(0 ..< 5)
        let clock = writer.floats([0, 1, 2], type: "SCALAR"), late = writer.floats([0.5, 1, 2], type: "SCALAR")
        let still: [Float] = [0, 0, 0], tangents = Array(repeating: still, count: 3)
        let line = writer.floats([1, 0, 0, 2, 0, 0, 3, 0, 0], type: "VEC3")
        let curve = writer.floats(zip(tangents, [[1, 0, 0], [2, 0, 0], [3, 0, 0]] as [[Float]]).flatMap { $0 + $1 + still }, type: "VEC3")
        let ways: [(input: Int, output: Int, name: String)] = [(clock, line, "LINEAR"), (clock, line, "STEP"), (clock, curve, "CUBICSPLINE"), (late, line, "LINEAR"), (clock, line, "LINEAR")]
        writer.animations = [[
            "samplers": ways.map { ["input": $0.input, "output": $0.output, "interpolation": $0.name] as [String: Any] },
            "channels": ways.indices.map { ["sampler": $0, "target": ["node": $0, "path": $0 == 4 ? "scale" : "translation"]] as [String: Any] },
        ]]
        let tracks = try XCTUnwrap(GLTFImporter.payload(from: writer.glb()).animations.first?.tracks)
        XCTAssertEqual(tracks.map(\.jointIndex), [0, 1, 2, 3, 4])
        XCTAssertEqual(tracks[0].times, [0, 1, 2])
        XCTAssertEqual(tracks[1].times, [0, Float(1) - 1e-4, 1, Float(2) - 1e-4, 2])
        XCTAssertEqual(tracks[1].translations, [1, 0, 0, 1, 0, 0, 2, 0, 0, 2, 0, 0, 3, 0, 0])
        XCTAssertGreaterThan(tracks[2].times.count, 5)
        XCTAssertEqual(tracks[3].times, [0.5, 1, 2])
        XCTAssertEqual(tracks[4].times, tracks[0].times)
        XCTAssertEqual(tracks[4].scales, tracks[0].translations)
    }
}
