import XCTest
import Loom3D
import LoomGLTF
import LoomModelPayload
import LoomUI

final class GLTFSurfaceMapTests: XCTestCase {
    private func png(_ width: Int, _ height: Int, _ pixels: [UInt8]) throws -> Data {
        Data(try XCTUnwrap(LoomPortablePNG.encodeRGBA(width: width, height: height, pixels: pixels)))
    }

    private func model(_ material: [String: Any], images: [Data], sets: [String] = ["TEXCOORD_0"]) throws -> ModelPreviewPayload {
        var w = GLTFWriter()
        var attributes = ["POSITION": w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true)]
        for (i, set) in sets.enumerated() { attributes[set] = w.floats([0, 0, 1, 0, Float(i), 1], type: "VEC2") }
        for image in images { _ = w.image(png: image) }
        w.materials = [material]
        w.meshes = [["primitives": [["attributes": attributes, "material": 0]]]]
        w.nodes = [["mesh": 0]]
        w.sceneNodes = [0]
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertNoThrow(try payload.validate(limits: .standard))
        XCTAssertEqual(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard), payload)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(payload.estimatedEncodedBytes()), payload.encoded().count)
        return payload
    }

    private func version(_ payload: ModelPreviewPayload) -> UInt8 { [UInt8](payload.encoded())[4] }

    func testOneImageServesAsOcclusionRoughnessAndMetalness() throws {
        let pixels: [UInt8] = [10, 20, 30, 255, 40, 50, 60, 255]
        let payload = try model(["normalTexture": ["index": 0, "scale": 0.5], "occlusionTexture": ["index": 1],
                                 "pbrMetallicRoughness": ["metallicRoughnessTexture": ["index": 1], "roughnessFactor": 0.75, "metallicFactor": 0.25]],
                                images: [try png(1, 1, [128, 128, 255, 255]), try png(2, 1, pixels)])
        let material = payload.materials[0]
        XCTAssertEqual([material.texture, material.normalTexture, material.finishTexture], [-1, 0, 1])
        XCTAssertEqual([material.normalScale, material.roughness, material.metalness], [0.5, 0.75, 0.25])
        XCTAssertEqual(payload.textures.map { [UInt8]($0.pixels) }, [[128, 128, 255, 255], pixels])
        XCTAssertEqual(version(payload), 3)
    }

    func testSeparateImagesArePackedWithTheStrengthOfTheOcclusion() throws {
        let gloss = try png(2, 1, [1, 20, 30, 255, 2, 50, 60, 255]), shade = try png(1, 2, [0, 9, 9, 255, 155, 9, 9, 255])
        let payload = try model(["occlusionTexture": ["index": 0, "strength": 0.5], "pbrMetallicRoughness": ["metallicRoughnessTexture": ["index": 1]]], images: [shade, gloss])
        XCTAssertEqual(payload.materials[0].finishTexture, 0)
        XCTAssertEqual(payload.textures.map { [$0.width, $0.height] }, [[2, 2]])
        XCTAssertEqual([UInt8](payload.textures[0].pixels), [128, 20, 30, 255, 128, 50, 60, 255, 205, 20, 30, 255, 205, 50, 60, 255])
    }

    func testRoughnessAloneLeavesTheOcclusionOpen() throws {
        let payload = try model(["pbrMetallicRoughness": ["metallicRoughnessTexture": ["index": 0]]], images: [try png(1, 1, [7, 20, 30, 255])])
        XCTAssertEqual([UInt8](payload.textures[0].pixels), [255, 20, 30, 255])
        XCTAssertEqual([payload.materials[0].roughness, payload.materials[0].metalness], [1, 1])
    }

    func testMapsFollowTheCoordinatesOfTheBaseColor() throws {
        let image = try png(1, 1, [0, 102, 51, 255])
        let look: [String: Any] = ["baseColorTexture": ["index": 0], "metallicRoughnessTexture": ["index": 0, "texCoord": 1]]
        let payload = try model(["normalTexture": ["index": 0, "texCoord": 1], "occlusionTexture": ["index": 0, "texCoord": 0], "pbrMetallicRoughness": look],
                                images: [image], sets: ["TEXCOORD_0", "TEXCOORD_1"])
        let material = payload.materials[0]
        XCTAssertEqual(material.normalTexture, -1)
        XCTAssertEqual(payload.textures.map { [UInt8]($0.pixels) }, [[0, 102, 51, 255], [0, 255, 255, 255]])
        XCTAssertEqual(material.finishTexture, 1)
        XCTAssertEqual(material.roughness, 0.4, accuracy: 0.003)
        XCTAssertEqual(material.metalness, 0.2, accuracy: 0.003)
    }

    func testMapsAloneChooseTheirOwnCoordinates() throws {
        let payload = try model(["normalTexture": ["index": 0, "texCoord": 1]], images: [try png(1, 1, [128, 128, 255, 255])], sets: ["TEXCOORD_0", "TEXCOORD_1"])
        XCTAssertEqual(payload.materials[0].normalTexture, 0)
        XCTAssertEqual(payload.meshes[0].texcoords, [0, 1, 1, 1, 1, 0])
    }

    func testModelsThatCannotUseMapsKeepTheirPayload() throws {
        let image = try png(1, 1, [0, 102, 51, 255])
        let maps: [String: Any] = ["normalTexture": ["index": 0], "occlusionTexture": ["index": 0], "pbrMetallicRoughness": ["metallicRoughnessTexture": ["index": 0]]]
        let bare = try model(maps, images: [image], sets: [])
        XCTAssertTrue(bare.textures.isEmpty)
        XCTAssertEqual(bare.materials[0].roughness, 0.4, accuracy: 0.003)
        XCTAssertLessThan(version(bare), 3)
        let unlit = try model(maps.merging(["extensions": ["KHR_materials_unlit": [String: Any]()]]) { $1 }, images: [image])
        XCTAssertTrue(unlit.textures.isEmpty)
        XCTAssertLessThan(version(unlit), 3)
    }

    func testMapsRepeatLikeTheBaseColor() throws {
        let flat = try png(1, 1, [128, 128, 255, 255]), gloss = try png(1, 1, [255, 102, 51, 255])
        func read(_ material: [String: Any], samplers: [Int]) throws -> ModelPreviewPayload.Material {
            var w = GLTFWriter()
            let attributes = ["POSITION": w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true), "TEXCOORD_0": w.floats([0, 0, 1, 0, 0, 1], type: "VEC2")]
            _ = (w.image(png: flat), w.image(png: gloss))
            for i in samplers.indices { w.textures[i]["sampler"] = samplers[i] }
            w.materials = [material]
            w.meshes = [["primitives": [["attributes": attributes, "material": 0]]]]
            w.nodes = [["mesh": 0]]
            w.sceneNodes = [0]
            var root = w.document(bufferURI: "data:application/octet-stream;base64," + w.bin.base64EncodedString())
            root["samplers"] = [["wrapS": 33071], ["wrapS": 10497]]
            return try XCTUnwrap(GLTFImporter.payload(from: JSONSerialization.data(withJSONObject: root)).materials.first)
        }
        let maps: [String: Any] = ["normalTexture": ["index": 0], "pbrMetallicRoughness": ["metallicRoughnessTexture": ["index": 1]]]
        let same = try read(maps, samplers: [0, 0])
        XCTAssertEqual([same.normalTexture, same.finishTexture], [0, 1])
        XCTAssertEqual(same.wrap, .init(u: .clamp))
        let different = try read(maps, samplers: [0, 1])
        XCTAssertEqual([different.normalTexture, different.finishTexture], [0, -1])
        XCTAssertEqual(different.wrap, .init(u: .clamp))
        XCTAssertEqual(different.roughness, 0.4, accuracy: 0.003)
    }

    func testMapsGiveWayWhenThePayloadIsTooLarge() throws {
        var w = GLTFWriter()
        let attributes = ["POSITION": w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true), "TEXCOORD_0": w.floats([0, 0, 1, 0, 0, 1], type: "VEC2")]
        for pixels in [[1, 2, 3, 255], [128, 128, 255, 255], [255, 102, 51, 255]] as [[UInt8]] { _ = w.image(png: try png(1, 1, pixels)) }
        w.materials = [["normalTexture": ["index": 1], "pbrMetallicRoughness": ["baseColorTexture": ["index": 0], "metallicRoughnessTexture": ["index": 2]]]]
        w.meshes = [["primitives": [["attributes": attributes, "material": 0]]]]
        w.nodes = [["mesh": 0]]
        w.sceneNodes = [0]
        let whole = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(whole.textures.count, 3)
        var options = GLTFImportOptions.standard
        options.limits.maxPayloadBytes = try XCTUnwrap(whole.estimatedEncodedBytes()) - 1
        let small = try GLTFImporter.payload(from: w.glb(), options: options), material = small.materials[0]
        XCTAssertEqual(small.textures.count, 1)
        XCTAssertEqual([material.texture, material.normalTexture, material.finishTexture], [0, -1, -1])
        XCTAssertEqual([material.roughness, material.metalness].map { ($0 * 100).rounded() }, [40, 20])
    }

    func testBrokenMapsAreLeftOut() throws {
        let broken: [Any] = [["index": 9], ["index": 0, "texCoord": -1], ["index": 0, "extensions": ["KHR_texture_transform": ["scale": [1]]]], "text", ["index": 1]]
        for map in broken {
            let payload = try model(["normalTexture": map, "occlusionTexture": map], images: [try png(1, 1, [1, 2, 3, 255]), Data([1, 2, 3])])
            XCTAssertTrue(payload.textures.isEmpty, "\(map)")
        }
    }

    func testDecoderRefusesMapsOutsideTheTextures() throws {
        var payload = try model(["normalTexture": ["index": 0]], images: [try png(1, 1, [128, 128, 255, 255])])
        for (normal, finish, scale) in [(Int32(1), Int32(-1), Float(1)), (0, 1, 1), (0, -1, .nan), (0, -1, .infinity)] {
            (payload.materials[0].normalTexture, payload.materials[0].finishTexture, payload.materials[0].normalScale) = (normal, finish, scale)
            XCTAssertThrowsError(try payload.validate(limits: .standard))
            XCTAssertThrowsError(try ModelPreviewPayload.decode(payload.encoded(), limits: .standard))
        }
    }
}
