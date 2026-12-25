import LoomWireBytes
import Foundation
import LoomSIMD
import LoomModelPayload
import LoomGLTF
import LoomUI
import Loom3D

extension LoomFuzz {
    static let gltfCorpus: [Data] = {
        var tri = GLTFWriter()
        let pos = tri.floats([0, 0, 0, 1, 0, 0, 0, 1, 0, 1, 1, 0], type: "VEC3", minMax: true)
        let uv = tri.floats([0, 0, 1, 0, 0, 1, 1, 1], type: "VEC2")
        let idx = tri.uint16([0, 1, 2, 2, 1, 3], type: "SCALAR")
        tri.materials = [["pbrMetallicRoughness": ["baseColorFactor": [0.5, 0.2, 0.1, 1.0], "metallicFactor": 0.3]]]
        tri.meshes = [["primitives": [["attributes": ["POSITION": pos, "TEXCOORD_0": uv], "indices": idx, "material": 0]]]]
        tri.nodes = [["children": [1], "rotation": [0, 0.7071, 0, 0.7071]], ["mesh": 0, "scale": [2, 2, 2]]]
        tri.sceneNodes = [0]
        var painted = tri
        let colors = painted.uint8([255, 0, 0, 255, 0, 255, 0, 128, 0, 0, 255, 0, 255, 255, 255, 255], type: "VEC4", normalized: true)
        for color in [[200, 100, 50, 128], [10, 20, 30, 255]] as [[UInt8]] {
            _ = painted.image(png: Data(LoomPortablePNG.encodeRGBA(width: 1, height: 1, pixels: color) ?? []))
        }
        painted.textures = [["source": 0, "sampler": 0], ["source": 1]]
        painted.materials = [
            ["alphaMode": "MASK", "alphaCutoff": 0.25, "pbrMetallicRoughness": ["baseColorTexture": ["index": 0]], "emissiveFactor": [1, 0.5, 0],
             "emissiveTexture": ["index": 1], "extensions": ["KHR_materials_emissive_strength": ["emissiveStrength": 2]]],
            ["alphaMode": "BLEND", "pbrMetallicRoughness": ["baseColorFactor": [0.5, 0.5, 0.5, 0.5], "baseColorTexture": ["index": 0]]],
        ]
        let shape: [String: Any] = ["POSITION": pos, "TEXCOORD_0": uv, "COLOR_0": colors]
        painted.meshes = [["primitives": [["attributes": shape, "indices": idx, "material": 0], ["attributes": shape, "indices": idx, "material": 1]]]]
        painted.nodes = [["children": [1, 2]], ["mesh": 0], ["mesh": 0, "extensions": ["KHR_node_visibility": ["visible": false]]]]
        var root = painted.document(bufferURI: "data:application/octet-stream;base64," + painted.bin.base64EncodedString())
        root["samplers"] = [["wrapS": 33071, "wrapT": 33648]]
        let paintedModel = (try? JSONSerialization.data(withJSONObject: root, options: .sortedKeys)) ?? Data()
        return [DemoGLTF3D.glb(), tri.glb(), tri.gltf(), compressedQuad, draco(), joinGLB(json: paintedModel, bin: Data())]
    }()

    private static let compressedQuad: Data = {
        func view(_ from: Int, _ length: Int, count: Int, stride: Int, mode: String, at offset: Int) -> [String: Any] {
            ["buffer": 1, "byteOffset": offset, "byteLength": count * stride, "extensions": ["EXT_meshopt_compression": [
                "buffer": 0, "byteOffset": from, "byteLength": length, "count": count, "byteStride": stride, "mode": mode,
            ]]]
        }
        let vertices = "oAAAAT8AAAD///8BPwAAAH59fgAAAQwAAAD/AQwAAAB+AAAAAQMAAAB+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
        let points = LoomBase64.decode(vertices) ?? Data(), triangles = LoomBase64.decode("4fAQAHaHVmd4qYZliWiYAWkAAA==") ?? Data()
        let root: [String: Any] = [
            "asset": ["version": "2.0"], "extensionsRequired": ["EXT_meshopt_compression"],
            "buffers": [["byteLength": points.count + triangles.count], ["byteLength": 60]],
            "bufferViews": [
                view(0, points.count, count: 4, stride: 12, mode: "ATTRIBUTES", at: 0),
                view(points.count, triangles.count, count: 6, stride: 2, mode: "TRIANGLES", at: 48),
            ],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"], ["bufferView": 1, "componentType": 5123, "count": 6, "type": "SCALAR"],
            ],
            "meshes": [["primitives": [["attributes": ["POSITION": 0], "indices": 1]]]], "nodes": [["mesh": 0]], "scenes": [["nodes": [0]]], "scene": 0,
        ]
        return joinGLB(json: (try? JSONSerialization.data(withJSONObject: root, options: .sortedKeys)) ?? Data(), bin: points + triangles)
    }()

    private static func draco() -> Data {
        let mesh = "RFJBQ08CAgEBAAAAGSACIAMACu/T6lOt6lPVqhr/ARFTB/kSUx4pQoH/AsxCA/8AAAABAAEAAAEACQMAAgIBAwkCAQACAQEJAwABAwEBAQAMD5ECkQIhBQc9CikcXQ8Jc8fXu91Jl76F//+/AP7nP3wC0P+KAAAQPQAEsEkAAHAXAACQfQAAeA9AADQC0AEAoHUAAHAcAADXAAsAwGYAAEA/AGwBAID1AAAwBwAA3AEQgEgCAIC2AARcB4BYAAC0BQAAAAD/BwAAAAAAAAAAAAAuWDC/AACAQAsFAQEACQPVAQN9Bc0MEQrsSRKhDhjqZSm+aV8mKxSorCjze1hTwh+Frt7SbICSkklk5bY2QEkuBnN1xI08KuTUD41SHgGSFSttI48LoCSR9qPuxH10BMTDvZ1UOuHb20dlIQkAUIoZKZlEhi6APBLJza0EOMstiUyCN9vZyiSeTAKOHSBtK5PrB3ek8qgQeYQEAAIgAAAACAP4MIUAAAAA/wAAAAAAAAAAAAAAMzMzPwgGAwEACQ+RApECIQU9CoUrB+r6Blz3iYa+/SPyseMV1DDCrhI/L84M8osP09UX7kOsYv5XcTxzyfpZvtdvEf+Jf/gANISgA/8AAAB/AAAA/wKzQQg="
        var writer = GLTFWriter()
        let view = writer.view(Data(base64Encoded: mesh) ?? Data())
        writer.accessors = [("VEC3", 5126, 70), ("VEC2", 5126, 70), ("VEC3", 5126, 70), ("SCALAR", 5123, 96)].map { ["type": $0.0, "componentType": $0.1, "count": $0.2] }
        let compressed: [String: Any] = ["bufferView": view, "attributes": ["POSITION": 2, "TEXCOORD_0": 0, "NORMAL": 1]]
        writer.meshes = [["primitives": [["attributes": ["POSITION": 0, "TEXCOORD_0": 1, "NORMAL": 2], "indices": 3, "extensions": ["KHR_draco_mesh_compression": compressed]] as [String: Any]]]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        writer.extensionsUsed = ["KHR_draco_mesh_compression"]
        return writer.glb()
    }

    static let gltfExtremes: [Any] = [-1, 0, 1, 2, 3, 255, 65535, 65536, 2_147_483_647, 4_294_967_295, 1e300, -1e300, 0.5, "", "SCALAR", "MAT4", "STEP", "CUBICSPLINE", [Any](), [String: Any](), NSNull(), true, [0, 0, 0], [1e30, 1e30, 1e30, 1e30]]

    static func splitGLB(_ data: Data) -> (JSON: Data, bin: Data)? {
        guard data.count >= 20 else { return nil }
        func u32(_ o: Int) -> Int { Int(data[o]) | Int(data[o + 1]) << 8 | Int(data[o + 2]) << 16 | Int(data[o + 3]) << 24 }
        let jsonLength = u32(12)
        guard 20 + jsonLength <= data.count else { return nil }
        let json = data.subdata(in: 20 ..< 20 + jsonLength)
        let binStart = 20 + jsonLength + 8
        let bin = binStart <= data.count ? data.subdata(in: binStart ..< data.count) : Data()
        return (json, bin)
    }

    static func joinGLB(json: Data, bin: Data) -> Data {
        var j = json
        while j.count % 4 != 0 { j.append(0x20) }
        var out = Data()
        func u32(_ v: Int) { LoomWireBytes.append(UInt32(truncatingIfNeeded: v), to: &out) }
        u32(0x4654_6C67); u32(2); u32(12 + 8 + j.count + (bin.isEmpty ? 0 : 8 + bin.count))
        u32(j.count); u32(0x4E4F_534A); out.append(j)
        if !bin.isEmpty { u32(bin.count); u32(0x004E_4942); out.append(bin) }
        return out
    }

    static func mutateJSON(_ value: Any, _ rng: inout LoomFuzzRng, depth: Int) -> Any {
        if depth > 0, rng.chance(20) { return rng.pick(gltfExtremes) }
        if var dict = value as? [String: Any], !dict.isEmpty {
            let keys = dict.keys.sorted()
            let k = rng.pick(keys)
            switch rng.below(10) {
            case 0: dict[k] = nil
            case 1: dict[k] = rng.pick(gltfExtremes)
            default: dict[k] = mutateJSON(dict[k]!, &rng, depth: depth + 1)
            }
            return dict
        }
        if var list = value as? [Any], !list.isEmpty {
            let i = rng.below(list.count)
            switch rng.below(8) {
            case 0: list.remove(at: i)
            case 1: list.append(list[i])
            case 2: list[i] = rng.pick(gltfExtremes)
            default: list[i] = mutateJSON(list[i], &rng, depth: depth + 1)
            }
            return list
        }
        return rng.pick(gltfExtremes)
    }

    static func mutateGLTF(_ rng: inout LoomFuzzRng) -> Data {
        let seed = rng.pick(gltfCorpus)
        if rng.chance(3) { return seed }
        if rng.chance(55), let parts = splitGLB(seed),
           let root = try? JSONSerialization.jsonObject(with: parts.JSON) {
            var mutated: Any = root
            for _ in 0 ..< 1 + rng.below(4) { mutated = mutateJSON(mutated, &rng, depth: 0) }
            if JSONSerialization.isValidJSONObject(mutated), let json = try? JSONSerialization.data(withJSONObject: mutated, options: .sortedKeys) {
                var bin = parts.bin
                if rng.chance(20), !bin.isEmpty { bin.removeSubrange(rng.below(bin.count) ..< bin.count) }
                return joinGLB(json: json, bin: bin)
            }
        }
        var bytes = [UInt8](seed)
        for _ in 0 ..< 1 + rng.below(6) {
            guard !bytes.isEmpty else { break }
            switch rng.below(6) {
            case 0: bytes[rng.below(bytes.count)] ^= UInt8(1 << rng.below(8))
            case 1: bytes[rng.below(bytes.count)] = UInt8(rng.below(256))
            case 2:
                if bytes.count >= 4 {
                    let at = rng.below(bytes.count / 4) * 4
                    writeWord(rng.pick(extremeU32), to: &bytes, at: at)
                }
            case 3: bytes.removeSubrange(rng.below(bytes.count) ..< bytes.count)
            case 4:
                let at = rng.below(bytes.count)
                let n = min(bytes.count - at, 1 + rng.below(24))
                bytes.insert(contentsOf: Array(bytes[at ..< at + n]), at: rng.below(bytes.count))
            default:
                let a = rng.below(bytes.count)
                bytes.removeSubrange(a ..< min(bytes.count, a + 1 + rng.below(16)))
            }
        }
        return Data(bytes)
    }

    static func executeGLTF(_ data: Data, _ rng: inout LoomFuzzRng) {
        _ = try? GLTFImporter.payload(from: data, options: .untrusted)
        guard let payload = try? GLTFImporter.payload(from: data, options: .plugin) else { return }
        let encoded = payload.encoded()
        guard let decoded = try? ModelPreviewPayload.decode(encoded, limits: .plugin),
              let asset = try? Model3DAsset(id: "fuzz", payload: decoded, limits: .plugin) else {
            fatalError("glTF import produced a payload that does not decode")
        }
        let player = AnimationPlayer3D(asset: asset)
        for clip in asset.clips.prefix(2) {
            player.play(clip: clip.name, loop: rng.chance(50), blend: rng.chance(50) ? 0.1 : 0)
            if let other = asset.clips.last {
                player.setLayers([AnimationLayer3D(clip: other.name, weight: Float(rng.below(11)) / 10, joint: rng.chance(50) ? asset.skeleton?.joints.first?.name : nil)])
            }
            player.advance(dt: Float(rng.below(200)) * 0.01)
            player.evaluatePose()
            applyMorphs(player)
        }
    }
}
