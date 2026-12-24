import Foundation
import Loom3D
import LoomModelPayload
import LoomUI
import XCTest
@testable import LoomGLTF

final class GLTFGlossyMaterialTests: XCTestCase {
    private typealias Picture = ModelPreviewPayload.Texture
    private let gold: [UInt8] = [189, 186, 109, 128], black: [UInt8] = [0, 0, 0, 255], cap: [UInt8] = [79, 25, 25, 255]

    private func document(_ materials: [[String: Any]], images: [[UInt8]], uris: [String]? = nil) -> Data {
        var w = GLTFWriter()
        let position = w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true), uv = w.floats([0, 0, 1, 0, 0, 1], type: "VEC2")
        w.meshes = [["primitives": materials.indices.map { ["attributes": ["POSITION": position, "TEXCOORD_0": uv, "TEXCOORD_1": uv], "material": $0] as [String: Any] }]]
        w.nodes = [["mesh": 0]]
        w.sceneNodes = [0]
        w.materials = materials
        var root = w.document(bufferURI: "data:application/octet-stream;base64," + Data(w.bin).base64EncodedString())
        root["images"] = images.indices.map { ["uri": uris?[$0] ?? "data:image/png;base64," + png(images[$0]).base64EncodedString()] }
        root["textures"] = images.indices.map { ["source": $0] }
        return try! JSONSerialization.data(withJSONObject: root)
    }

    private func png(_ pixels: [UInt8]) -> Data { Data(LoomPortablePNG.encodeRGBA(width: pixels.count / 4, height: 1, pixels: pixels) ?? []) }

    private func glossy(_ json: [String: Any], mode: String = "OPAQUE") -> [String: Any] {
        ["alphaMode": mode, "extensions": ["KHR_materials_pbrSpecularGlossiness": json]]
    }

    private func pixels(_ payload: ModelPreviewPayload, _ material: Int = 0) -> [UInt8] {
        let texture = payload.materials[material].texture
        return texture < 0 ? [] : Array(payload.textures[Int(texture)].pixels)
    }

    private func assertColor(_ found: [UInt8], _ wanted: [UInt8], line: UInt = #line) {
        XCTAssertEqual(found.count, wanted.count, line: line)
        for (a, b) in zip(found, wanted) { XCTAssertEqual(Int(a), Int(b), accuracy: 1, "\(found)", line: line) }
    }

    func testEveryTexelOfAGlossyMaterialFollowsTheFormulaOfKhronos() throws {
        let samples: [(diffuse: [UInt8], specular: [UInt8], metalness: Float, color: [UInt8])] = [
            ([0, 0, 0], [189, 186, 109], 1.0000, [189, 186, 109]),
            ([79, 25, 25], [55, 55, 55], 0.0000, [79, 25, 25]),
            ([122, 117, 63], [138, 131, 77], 0.6068, [167, 160, 88]),
            ([10, 20, 30], [200, 100, 50], 0.9906, [200, 102, 58]),
            ([200, 100, 50], [0, 0, 0], 0.0000, [204, 102, 51]),
        ]
        func picture(_ colors: [[UInt8]]) -> ModelPreviewPayload.Texture { .init(width: colors.count, height: 1, pixels: Data(colors.flatMap { $0 + [255] })) }
        let glossy = GLTFGlossyMaterial(diffuse: [1, 1, 1], specular: [1, 1, 1])
        let made = try XCTUnwrap(glossy.convert(picture(samples.map(\.diffuse)), picture(samples.map(\.specular))))
        for (i, part) in made.texture.pixels.enumerated() where i % 4 < 3 { XCTAssertEqual(Int(part), Int(samples[i / 4].color[i % 4]), accuracy: 1, "\(i)") }
        XCTAssertEqual(made.metalness, samples.reduce(0) { $0 + $1.metalness } / Float(samples.count), accuracy: 1e-3)
        XCTAssertNil(glossy.convert(nil, nil))
    }

    func testReadsFactorsWithoutTextures() throws {
        let payload = try GLTFImporter.payload(from: document([
            glossy(["diffuseFactor": [0, 0, 0, 1], "specularFactor": [1, 0.8, 0.3], "glossinessFactor": 0.75]),
            glossy(["diffuseFactor": [0.5, 0, 0, 1], "specularFactor": [0, 0, 0], "glossinessFactor": 0]),
            glossy(["diffuseFactor": [0.5, 0.2, 0.1, 1]]),
        ], images: []))
        XCTAssertEqual(payload.materials[0].color.y, GLTFMath.srgb(0.8), accuracy: 1e-3)
        XCTAssertEqual(payload.materials[0].metalness, 1, accuracy: 1e-4)
        XCTAssertEqual(payload.materials[0].roughness, 0.25)
        XCTAssertEqual([payload.materials[1].metalness, payload.materials[1].roughness], [0, 1])
        XCTAssertEqual(payload.materials[2].color, [1, 1, 1, 1])
    }

    func testTheGlossinessComesFromTheTextureAndTheFactor() throws {
        func roughness(_ factor: Double) throws -> Float {
            try GLTFImporter.payload(from: document([glossy(["specularGlossinessTexture": ["index": 0], "glossinessFactor": factor])], images: [gold])).materials[0].roughness
        }
        XCTAssertEqual(try roughness(1), 1 - 128 / 255, accuracy: 0.01)
        XCTAssertEqual(try roughness(0.5), 1 - 64 / 255, accuracy: 0.01)
        XCTAssertEqual(try roughness(0), 1)
    }

    func testAnUnreadableSpecularTextureMeansPlastic() throws {
        for texture in [["index": 9], ["index": 1], ["index": 0, "texCoord": 7]] as [[String: Any]] {
            var root = try XCTUnwrap(JSONSerialization.jsonObject(with: document([glossy(["diffuseTexture": ["index": 0], "specularGlossinessTexture": texture])], images: [cap, gold])) as? [String: Any])
            root["images"] = [["uri": "data:image/png;base64," + png(cap).base64EncodedString()], ["uri": "data:image/png;base64,AAAA"]]
            let payload = try GLTFImporter.payload(from: JSONSerialization.data(withJSONObject: root))
            XCTAssertEqual(payload.materials[0].metalness, 0)
            assertColor(pixels(payload), cap)
        }
    }

    func testTheLargerPictureGivesTheSize() throws {
        let both: [String: Any] = ["diffuseTexture": ["index": 0], "specularGlossinessTexture": ["index": 1]]
        let first = try GLTFImporter.payload(from: document([glossy(both)], images: [black, gold + [0, 0, 0, 255]]))
        XCTAssertEqual(first.textures.map(\.width), [2])
        assertColor(Array(pixels(first).prefix(4)), [189, 186, 109, 255])
        let second = try GLTFImporter.payload(from: document([glossy(both)], images: [cap + black, [55, 55, 55, 255]]))
        assertColor(pixels(second), cap + black)
    }

    func testDifferentCoordinatesUseTheAverageOfTheSpecularTexture() throws {
        let both: [String: Any] = ["diffuseTexture": ["index": 0], "specularGlossinessTexture": ["index": 1, "extensions": ["KHR_texture_transform": ["scale": [2, 2]]]]]
        let payload = try GLTFImporter.payload(from: document([glossy(both)], images: [black, gold]))
        assertColor(pixels(payload), [189, 186, 109, 255])
        XCTAssertEqual(payload.materials[0].metalness, 1, accuracy: 1e-3)
    }

    func testCutOutsAndBlendedMaterialsKeepTheirDiffuseTexture() throws {
        for mode in ["MASK", "BLEND"] {
            let payload = try GLTFImporter.payload(from: document([glossy(["diffuseFactor": [1, 1, 1, 0.5], "diffuseTexture": ["index": 0], "specularGlossinessTexture": ["index": 1]], mode: mode)], images: [[200, 100, 50, 128], gold]))
            XCTAssertEqual(pixels(payload), [100, 50, 25, 128])
            XCTAssertEqual([payload.materials[0].metalness, payload.materials[0].color.w], [0, 0.5])
        }
    }

    func testOrdinaryTexturesComeFirst() throws {
        var materials = (1...12).map { glossy(["diffuseFactor": [Double($0) / 12, 1, 1, 1], "diffuseTexture": ["index": 0]]) }
        materials.append(["pbrMetallicRoughness": ["baseColorTexture": ["index": 1]]])
        var options = GLTFImportOptions.standard, asked = 0
        options.limits.maxTextures = 4
        options.resolveURI = { name in
            asked += 1
            return self.png(name == "a.png" ? self.cap : self.gold)
        }
        let payload = try GLTFImporter.payload(from: document(materials, images: [cap, gold], uris: ["a.png", "b.png"]), options: options)
        XCTAssertEqual(payload.textures.count, 4)
        assertColor(pixels(payload, 12), [189, 186, 109, 255])
        XCTAssertLessThan(asked, 8)
        options.limits.maxPayloadBytes = try XCTUnwrap(payload.estimatedEncodedBytes()) - 1
        let small = try GLTFImporter.payload(from: document(materials, images: [cap, gold], uris: ["a.png", "b.png"]), options: options)
        XCTAssertEqual(small.textures.count, 1)
        assertColor(pixels(small, 12), [189, 186, 109, 255])
    }
}
