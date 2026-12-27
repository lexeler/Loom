import Foundation
import Loom3D
import LoomModelPayload
import LoomUI
import XCTest
@testable import LoomGLTF

final class GLTFMaterialTests: XCTestCase {
    private let full: Float = 0.99999994

    private func document(_ material: [String: Any], samplers: [[String: Any]] = [], nodes: [[String: Any]] = [["mesh": 0]], roots: [Int] = [0]) -> Data {
        var w = GLTFWriter()
        let position = w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true), uv = w.floats([0, 0, 1, 0, 0, 1], type: "VEC2")
        w.meshes = [["primitives": [["attributes": ["POSITION": position, "TEXCOORD_0": uv, "TEXCOORD_1": uv], "material": 0]]]]
        w.nodes = nodes
        w.sceneNodes = roots
        w.materials = [material]
        var root = w.document(bufferURI: "data:application/octet-stream;base64," + Data(w.bin).base64EncodedString())
        func image(_ color: [UInt8]) -> [String: Any] {
            ["uri": "data:image/png;base64," + Data(LoomPortablePNG.encodeRGBA(width: 1, height: 1, pixels: color) ?? []).base64EncodedString()]
        }
        root["images"] = [image([200, 100, 50, 128]), image([10, 20, 30, 255])]
        root["textures"] = [["source": 0, "sampler": 0], ["source": 1, "sampler": 1]]
        root["samplers"] = samplers
        return try! JSONSerialization.data(withJSONObject: root)
    }

    private func material(_ json: [String: Any], samplers: [[String: Any]] = []) throws -> ModelPreviewPayload.Material {
        let payload = try GLTFImporter.payload(from: document(json, samplers: samplers))
        XCTAssertEqual(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard), payload)
        return try XCTUnwrap(payload.materials.first)
    }

    func testReadsTheCoverageOfAMaterial() throws {
        XCTAssertEqual(try material([:]).coverage, .opaque)
        XCTAssertEqual(try material(["alphaMode": "MASK"]).coverage, .mask(cutoff: 0.5))
        XCTAssertEqual(try material(["alphaMode": "MASK", "alphaCutoff": 0.25]).coverage, .mask(cutoff: 0.25))
        XCTAssertEqual(try material(["alphaMode": "MASK", "alphaCutoff": 7]).coverage, .mask(cutoff: 1))
        XCTAssertEqual(try material(["alphaMode": "BLEND", "alphaCutoff": 0.25]).coverage, .blend)
    }

    func testReadsHowTexturesContinue() throws {
        let texture = ["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]]]
        XCTAssertEqual(try material(texture).wrap, .init())
        XCTAssertEqual(try material(texture, samplers: [["wrapS": 33071, "wrapT": 33648]]).wrap, .init(u: .clamp, v: .mirror))
        XCTAssertEqual(try material(texture, samplers: [["wrapS": 1]]).wrap, .init())
        XCTAssertEqual(try material([:], samplers: [["wrapS": 33071]]).wrap, .init())
    }

    func testReadsEmission() throws {
        XCTAssertEqual(try material(["emissiveFactor": [0, 0, 0]]).emission, .init())
        XCTAssertEqual(try material(["emissiveFactor": [1, 0, 0]]).emission, .init(color: [full, 0, 0]))
        let strong: [String: Any] = ["emissiveFactor": [0.25, 0, 0], "extensions": ["KHR_materials_emissive_strength": ["emissiveStrength": 4]]]
        XCTAssertEqual(try material(strong).emission.color, [full, 0, 0])
        let painted = try material(["emissiveFactor": [1, 1, 1], "emissiveTexture": ["index": 1]], samplers: [[:], ["wrapS": 33071]])
        XCTAssertEqual(painted.emission, .init(color: [full, full, full], texture: 0, wrap: .init(u: .clamp)))
        XCTAssertEqual(painted.texture, -1)
        XCTAssertEqual(try material(["emissiveFactor": [1, 1, 1], "extensions": ["KHR_materials_unlit": [:]]]).emission, .init())
    }

    func testAnEmissiveTextureNeedsThePlacesOfTheBaseColor() throws {
        func both(_ emissive: [String: Any]) throws -> ModelPreviewPayload.Material {
            try material(["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]], "emissiveFactor": [1, 1, 1], "emissiveTexture": emissive])
        }
        XCTAssertEqual(try both(["index": 1]).emission.texture, 1)
        XCTAssertEqual(try both(["index": 1, "texCoord": 0]).emission.texture, 1)
        XCTAssertEqual(try both(["index": 1, "texCoord": 1]).emission, .init())
    }

    func testPlainMaterialsKeepTheirBytes() throws {
        let plain = try GLTFImporter.payload(from: document([:]))
        XCTAssertEqual(Array(plain.encoded().prefix(8)), [0x54, 0x47, 0x4D, 0x33, 2, 0, 0, 0])
        XCTAssertEqual(Array(try GLTFImporter.payload(from: document(["alphaMode": "BLEND"])).encoded().prefix(8)), [0x54, 0x47, 0x4D, 0x33, 3, 0, 0, 0])
    }

    func testRefusesDamagedSurfaces() throws {
        let bytes = try GLTFImporter.payload(from: document(["alphaMode": "MASK", "emissiveFactor": [1, 0, 0]])).encoded()
        let start = 32 + 36
        XCTAssertNoThrow(try ModelPreviewPayload.decode(bytes, limits: .standard))
        for (word, value) in [(0, UInt32(3)), (0, 0), (1, Float.nan.bitPattern), (1, Float(1.5).bitPattern), (2, 3), (2, 16), (3, Float(2).bitPattern), (3, Float.infinity.bitPattern), (6, 0), (7, 12)] {
            var damaged = bytes
            for part in 0..<4 { damaged[start + word * 4 + part] = UInt8(truncatingIfNeeded: value >> UInt32(part * 8)) }
            XCTAssertThrowsError(try ModelPreviewPayload.decode(damaged, limits: .standard), "word \(word) value \(value)")
        }
        var old = bytes
        old[4] = 2
        XCTAssertThrowsError(try ModelPreviewPayload.decode(old, limits: .standard))
        for count in start..<start + 32 { XCTAssertThrowsError(try ModelPreviewPayload.decode(bytes.prefix(count), limits: .standard)) }
    }

    private func colored(_ accessor: (inout GLTFWriter) -> Int) throws -> ModelPreviewPayload {
        var w = GLTFWriter()
        let position = w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true), color = accessor(&w)
        w.meshes = [["primitives": [["attributes": ["POSITION": position, "COLOR_0": color]]]]]
        w.nodes = [["mesh": 0]]
        w.sceneNodes = [0]
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard), payload)
        return payload
    }

    func testReadsVertexColors() throws {
        XCTAssertEqual(try colored { $0.floats([1, 0, 0, 0, 1, 0, 0, 0, 0.5], type: "VEC3") }.meshes[0].colors, [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 188, 255])
        XCTAssertEqual(try colored { $0.uint8([255, 0, 0, 128, 0, 255, 0, 255, 0, 0, 255, 0], type: "VEC4", normalized: true) }.meshes[0].colors,
                       [255, 0, 0, 128, 0, 255, 0, 255, 0, 0, 255, 0])
        let white = try colored { $0.floats([Float](repeating: 1, count: 12), type: "VEC4") }
        XCTAssertEqual(white.meshes[0].colors, [])
        XCTAssertFalse(white.requiresVersion3)
        for wrong in [{ $0.floats([1, 0, 0], type: "VEC3") }, { $0.floats([1, 0, 0], type: "SCALAR") }, { $0.floats([1, 0, 0, 0, .nan, 0, 0, 0, 1], type: "VEC3") }] as [(inout GLTFWriter) -> Int] {
            XCTAssertEqual(try colored(wrong).meshes[0].colors, [])
        }
        var short = try colored { $0.floats([1, 0, 0, 0, 1, 0, 0, 0, 0.5], type: "VEC3") }
        short.meshes[0].colors.removeLast()
        XCTAssertThrowsError(try short.validate(limits: .standard))
    }

    func testBrokenGlowIsLeftOutAndTheModelOpens() throws {
        for texture in [["index": 99], ["index": -1], ["index": "a"], [:], ["index": 1, "texCoord": 7], ["index": 1, "extensions": ["KHR_texture_transform": ["scale": [1]]]]] as [[String: Any]] {
            XCTAssertEqual(try material(["emissiveFactor": [1, 1, 1], "emissiveTexture": texture]).emission, .init(), "\(texture)")
        }
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: document(["emissiveFactor": [1, 1, 1], "emissiveTexture": ["index": 1]])) as? [String: Any])
        root["images"] = [["uri": "paint.png"], ["uri": "glow.png"]]
        var options = GLTFImportOptions.standard
        options.resolveURI = { _ in nil }
        XCTAssertEqual(try GLTFImporter.payload(from: JSONSerialization.data(withJSONObject: root), options: options).materials[0].emission, .init())
    }

    func testColorsAndGlowGiveWayWhenThePayloadIsTooLarge() throws {
        let glowing = document(["pbrMetallicRoughness": ["baseColorTexture": ["index": 0]], "emissiveFactor": [1, 1, 1], "emissiveTexture": ["index": 1]])
        let whole = try GLTFImporter.payload(from: glowing)
        XCTAssertEqual(whole.textures.count, 2)
        var options = GLTFImportOptions.standard
        options.limits.maxPayloadBytes = try XCTUnwrap(whole.estimatedEncodedBytes()) - 1
        let small = try GLTFImporter.payload(from: glowing, options: options)
        XCTAssertEqual(small.textures.count, 1)
        XCTAssertEqual(small.materials[0].texture, 0)
        XCTAssertEqual(small.materials[0].emission, .init())
    }

    func testHiddenNodesAreNotDrawn() throws {
        let hidden = ["KHR_node_visibility": ["visible": false]]
        func meshes(_ nodes: [[String: Any]]) throws -> Int { try GLTFImporter.payload(from: document([:], nodes: nodes)).meshes.count }
        XCTAssertEqual(try meshes([["mesh": 0, "children": [1]], ["mesh": 0]]), 2)
        XCTAssertEqual(try meshes([["mesh": 0, "children": [1]], ["mesh": 0, "extensions": hidden]]), 1)
        XCTAssertEqual(try meshes([["mesh": 0, "children": [1, 3]], ["extensions": hidden, "children": [2]], ["mesh": 0], ["mesh": 0]]), 2)
        XCTAssertEqual(try meshes([["mesh": 0, "extensions": hidden]]), 1)
        XCTAssertEqual(try meshes([["children": [1]], ["mesh": 0, "extensions": hidden]]), 1)
    }

    func testNamesWithEscapesAreFoundAsTheyAreOnDisk() throws {
        var w = GLTFWriter()
        let position = w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true)
        w.meshes = [["primitives": [["attributes": ["POSITION": position]]]]]
        w.nodes = [["mesh": 0]]
        w.sceneNodes = [0]
        let json = try JSONSerialization.data(withJSONObject: w.document(bufferURI: "my%20model.bin")), bin = Data(w.bin)
        var asked: [String] = [], options = GLTFImportOptions.standard
        options.resolveURI = {
            asked.append($0)
            return $0 == "my model.bin" ? bin : nil
        }
        XCTAssertNoThrow(try GLTFImporter.payload(from: json, options: options))
        XCTAssertEqual(asked, ["my%20model.bin", "my model.bin"])
        asked = []
        for name in ["%252e%252e/x.bin", "a/%252e%252e/%252e%252e/x.bin", "%255c%255chost.bin"] {
            XCTAssertThrowsError(try GLTFImporter.payload(from: JSONSerialization.data(withJSONObject: w.document(bufferURI: name)), options: options))
        }
        XCTAssertEqual(asked, ["%252e%252e/x.bin", "a/%252e%252e/%252e%252e/x.bin", "%255c%255chost.bin"])
    }
}
