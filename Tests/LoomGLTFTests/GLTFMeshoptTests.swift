import Foundation
import LoomModelPayload
import LoomWireBytes
import XCTest
@testable import LoomGLTF

final class GLTFMeshoptTests: XCTestCase {
    private let positions = Data(base64Encoded: "oAAAAT8AAAD///8BPwAAAH59fgAAAQwAAAD/AQwAAAB+AAAAAQMAAAB+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")!
    private let triangles = Data(base64Encoded: "4fAQAHaHVmd4qYZliWiYAWkAAA==")!

    private func quad(name: String = "EXT_meshopt_compression", _ change: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        func view(_ from: Int, _ data: Data, _ count: Int, _ stride: Int, _ mode: String, at offset: Int) -> [String: Any] {
            ["buffer": 1, "byteOffset": offset, "byteLength": count * stride, "extensions": [name: [
                "buffer": 0, "byteOffset": from, "byteLength": data.count, "count": count, "byteStride": stride, "mode": mode,
            ]]]
        }
        let data = positions + triangles
        var json: [String: Any] = [
            "asset": ["version": "2.0"], "extensionsUsed": [name], "extensionsRequired": [name],
            "buffers": [["byteLength": data.count, "uri": "data:application/octet-stream;base64," + data.base64EncodedString()], ["byteLength": 60]],
            "bufferViews": [view(0, positions, 4, 12, "ATTRIBUTES", at: 0), view(positions.count, triangles, 6, 2, "TRIANGLES", at: 48)],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0.5]],
                ["bufferView": 1, "componentType": 5123, "count": 6, "type": "SCALAR"],
            ],
            "meshes": [["primitives": [["attributes": ["POSITION": 0], "indices": 1]]]], "nodes": [["mesh": 0]], "scenes": [["nodes": [0]]], "scene": 0,
        ]
        change(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    private var copyURI: String {
        var data = Data()
        LoomWireBytes.appendWords([0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0.5] as [Float], to: &data)
        LoomWireBytes.appendWords([0, 1, 2, 2, 1, 3] as [UInt16], to: &data)
        return "data:application/octet-stream;base64," + data.base64EncodedString()
    }

    private func plainQuad() throws -> Data {
        try quad {
            $0["extensionsUsed"] = nil
            $0["extensionsRequired"] = nil
            $0["buffers"] = [["byteLength": 60, "uri": copyURI]]
            $0["bufferViews"] = [["buffer": 0, "byteLength": 48], ["buffer": 0, "byteOffset": 48, "byteLength": 12]]
        }
    }

    private func change(_ json: inout [String: Any], view: Int, _ key: String, _ value: Any) {
        var views = json["bufferViews"] as! [[String: Any]]
        var all = views[view]["extensions"] as! [String: [String: Any]]
        for name in all.keys { all[name]![key] = value }
        views[view]["extensions"] = all
        json["bufferViews"] = views
    }

    private func changeBuffer(_ json: inout [String: Any], _ index: Int, _ key: String, _ value: Any?) {
        var buffers = json["buffers"] as! [[String: Any]]
        buffers[index][key] = value
        json["buffers"] = buffers
    }

    private func quadWithCopy(_ change: (inout [String: Any]) -> Void) throws -> Data {
        try quad {
            $0["extensionsRequired"] = nil
            changeBuffer(&$0, 1, "uri", copyURI)
            change(&$0)
        }
    }

    private func assertRefused(_ data: Data, options: GLTFImportOptions = .standard, limit: Bool = false, line: UInt = #line) {
        XCTAssertThrowsError(try GLTFImporter.payload(from: data, options: options), line: line) { error in
            switch error as? GLTFError {
            case .malformed: XCTAssertFalse(limit, "\(error)", line: line)
            case .limitExceeded: XCTAssertTrue(limit, "\(error)", line: line)
            default: XCTFail("\(error)", line: line)
            }
        }
    }

    func testReadsTheCopyWhenTheExtensionIsOptional() throws {
        let plain = try GLTFImporter.payload(from: plainQuad()).encoded()
        let damaged = "data:application/octet-stream;base64," + Data(count: positions.count + triangles.count).base64EncodedString()
        let changes: [(String, (inout [String: Any]) -> Void)] = [
            ("intact", { _ in }),
            ("damaged", { self.changeBuffer(&$0, 0, "uri", damaged) }),
            ("unknown filter", { self.change(&$0, view: 0, "filter", "FUTURE") }),
            ("missing file", { self.changeBuffer(&$0, 0, "uri", "packed.bin") }),
            ("no data", { self.changeBuffer(&$0, 0, "uri", nil) }),
            ("tagged copy", { self.changeBuffer(&$0, 1, "extensions", ["EXT_meshopt_compression": ["fallback": true]]) }),
        ]
        for (name, change) in changes {
            XCTAssertEqual(try GLTFImporter.payload(from: quadWithCopy(change)).encoded(), plain, name)
        }
    }

    func testMissingDataIsAnErrorWhereItIsNeeded() throws {
        let load = { (data: Data) in _ = try GLTFImporter.payload(from: data) }
        XCTAssertThrowsError(try load(quad { changeBuffer(&$0, 0, "uri", "packed.bin") }))
        XCTAssertThrowsError(try load(quad { changeBuffer(&$0, 0, "uri", nil) }))
        XCTAssertThrowsError(try load(quadWithCopy { changeBuffer(&$0, 1, "uri", "copy.bin") }))
        XCTAssertThrowsError(try load(quadWithCopy {
            changeBuffer(&$0, 1, "uri", nil)
            changeBuffer(&$0, 0, "uri", "packed.bin")
        }))
        XCTAssertNoThrow(try load(quadWithCopy { changeBuffer(&$0, 1, "uri", nil) }))
        XCTAssertThrowsError(try load(quadWithCopy {
            changeBuffer(&$0, 0, "uri", "packed.bin")
            var views = $0["bufferViews"] as! [[String: Any]]
            views.append(["buffer": 0, "byteLength": 4])
            $0["bufferViews"] = views
        }))
    }

    func testRefusesCompressedViewsThatDoNotFit() throws {
        for (key, value) in [("byteLength", 4000), ("byteOffset", 4000), ("count", 3), ("byteStride", 16), ("byteStride", 0), ("buffer", 1), ("buffer", 2), ("mode", "POINTS"), ("filter", "OCTAHEDRAL"), ("filter", 1)] as [(String, Any)] {
            assertRefused(try quad { change(&$0, view: 0, key, value) })
        }
        assertRefused(try quad { json in
            var views = json["bufferViews"] as! [[String: Any]]
            views[1]["extensions"] = nil
            json["bufferViews"] = views
        })
        assertRefused(try quad { json in
            var buffers = json["buffers"] as! [[String: Any]]
            buffers[1]["byteLength"] = 59
            json["buffers"] = buffers
        })
    }

    func testLimitsTheDecompressedSizeBeforeReading() throws {
        let count = 1 << 24
        let large = try quad { json in
            var buffers = json["buffers"] as! [[String: Any]]
            buffers[1]["byteLength"] = count * 12
            json["buffers"] = buffers
            var views = json["bufferViews"] as! [[String: Any]]
            views[0]["byteLength"] = count * 12
            views[1]["byteOffset"] = 0
            json["bufferViews"] = views
            change(&json, view: 0, "count", count)
        }
        assertRefused(large, limit: true)
        var small = GLTFImportOptions.standard
        small.maxBufferBytes = positions.count + triangles.count + 59
        assertRefused(try quad(), options: small, limit: true)
        small.maxBufferBytes += 1
        XCTAssertNoThrow(try GLTFImporter.payload(from: quad(), options: small))
    }

    func testWrongSizesAreRefusedInEveryField() throws {
        let values = [0, 1, positions.count, positions.count + 1, 1 << 27, 1 << 27 + 1, Int(Int32.max), Int(Int32.max) + 1, Int.max]
        for value in values {
            for key in ["count", "byteStride", "byteLength", "byteOffset"] {
                if key == "byteOffset", value == 0 { continue }
                if key == "byteLength", value == positions.count { continue }
                assertRefused(try quad { change(&$0, view: 0, key, value) })
            }
        }
        for value in values where value < 60 { assertRefused(try quad { changeBuffer(&$0, 1, "byteLength", value) }) }
        for value in [60, 1 << 27 + 1, Int(Int32.max)] {
            XCTAssertNoThrow(try GLTFImporter.payload(from: quad { changeBuffer(&$0, 1, "byteLength", value) }))
        }
        assertRefused(try quad { changeBuffer(&$0, 1, "byteLength", Int.max) })
        for count in values where count != 4 {
            let isOverLimit = count >= 1 << 27 && count <= Int(Int32.max) / 12
            assertRefused(try quad { json in
                changeBuffer(&json, 1, "byteLength", Int(Int32.max))
                var views = json["bufferViews"] as! [[String: Any]]
                views[0]["byteLength"] = count > Int.max / 12 ? count : count * 12
                json["bufferViews"] = views
                change(&json, view: 0, "count", count)
            }, limit: isOverLimit)
        }
    }

    func testManyViewsOfOnePieceShareTheLimitOfTheFile() throws {
        let count = 1 << 16, size = count * 4
        let zeros = Data([0xA1]) + Data(repeating: 0xAA, count: count / 256) + Data(count: 24)
        func model(_ copies: Int) throws -> Data {
            try quad { json in
                let data = positions + triangles + zeros
                changeBuffer(&json, 0, "uri", "data:application/octet-stream;base64," + data.base64EncodedString())
                changeBuffer(&json, 0, "byteLength", data.count)
                changeBuffer(&json, 1, "byteLength", size)
                let view: [String: Any] = ["buffer": 1, "byteLength": size, "extensions": ["EXT_meshopt_compression": [
                    "buffer": 0, "byteOffset": positions.count + triangles.count, "byteLength": zeros.count, "count": count, "byteStride": 4, "mode": "ATTRIBUTES",
                ]]]
                json["bufferViews"] = json["bufferViews"] as! [[String: Any]] + [[String: Any]](repeating: view, count: copies)
            }
        }
        var options = GLTFImportOptions.standard
        options.maxBufferBytes = 4 * size + 1000
        XCTAssertNoThrow(try GLTFImporter.payload(from: model(4), options: options))
        assertRefused(try model(5), options: options, limit: true)
        assertRefused(try model(1000), options: options, limit: true)
    }
}
