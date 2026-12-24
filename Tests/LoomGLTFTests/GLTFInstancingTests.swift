import XCTest
import Loom3D
import LoomGLTF
import LoomModelPayload

final class GLTFInstancingTests: XCTestCase {
    private let ext = "EXT_mesh_gpu_instancing"

    private func triangle() -> GLTFWriter {
        var w = GLTFWriter()
        let position = w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true)
        let normal = w.floats([1, 1, 0, 1, 1, 0, 1, 1, 0], type: "VEC3")
        w.meshes = [["primitives": [["attributes": ["POSITION": position, "NORMAL": normal]]]]]
        w.nodes = [["mesh": 0]]
        w.sceneNodes = [0]
        w.extensionsUsed = [ext]
        return w
    }

    private func setInstances(_ w: inout GLTFWriter, _ attributes: [String: Int]) {
        w.nodes[0]["extensions"] = [ext: ["attributes": attributes]]
    }

    func testRequiredExtensionComposesWorldAndLocalTRSWithoutDuplicatingChildren() throws {
        var w = triangle()
        let t = w.floats([1, 0, 0, 0, 2, 0], type: "VEC3")
        let r = w.uint8([0, 0, 127, 0, 0, 0, 0, 127], type: "VEC4", normalized: true)
        w.accessors[r]["componentType"] = 5120
        let s = w.floats([2, 1, 1, -1, 1, 1], type: "VEC3")
        setInstances(&w, ["TRANSLATION": t, "ROTATION": r, "SCALE": s])
        w.nodes[0]["children"] = [1]
        w.nodes[0]["translation"] = [3, 0, 0]
        w.nodes.append(["mesh": 0, "translation": [0, 5, 0]])
        w.nodes.append(["children": [0], "scale": [2, 1, 1]])
        w.sceneNodes = [2]
        var root = w.document(bufferURI: "data:application/octet-stream;base64," + w.bin.base64EncodedString())
        root["extensionsRequired"] = [ext]
        let data = try JSONSerialization.data(withJSONObject: root)
        let payload = try GLTFImporter.payload(from: data, options: .untrusted)
        XCTAssertEqual(payload.meshes.count, 3)
        let first = try XCTUnwrap(payload.meshes.first)
        XCTAssertEqual(first.positions, [8, 0, 0, 4, 0, 0, 8, -1, 0])
        XCTAssertEqual(first.normals[0], -1 / sqrt(Float(17)), accuracy: 1e-5)
        XCTAssertEqual(first.normals[1], -4 / sqrt(Float(17)), accuracy: 1e-5)
        XCTAssertEqual(first.indices, [0, 1, 2])
        XCTAssertEqual(payload.meshes[1].positions, [6, 2, 0, 4, 2, 0, 6, 3, 0])
        XCTAssertEqual(payload.meshes[1].indices, [0, 2, 1])
        XCTAssertEqual(payload.meshes[2].positions, [6, 5, 0, 8, 5, 0, 6, 6, 0])
        XCTAssertEqual(payload.materials.count, 1)
        let decoded = try ModelPreviewPayload.decode(payload.encoded(), limits: .untrusted)
        XCTAssertEqual(decoded.meshes.map(\.positions), payload.meshes.map(\.positions))
    }

    func testInterleavedTransformsAndInactiveScene() throws {
        var w = triangle()
        let t = w.floats([2, 0, 0, 0, 0, 0, 1, 4, 0, 0, 0, 0, 1, 0], type: "VEC3")
        let view = try XCTUnwrap(w.accessors[t]["bufferView"] as? Int)
        w.bufferViews[view]["byteStride"] = 28
        w.accessors[t]["count"] = 2
        let r = w.accessors.count
        w.accessors.append(["componentType": 5126, "type": "VEC4", "bufferView": view, "byteOffset": 12, "count": 2])
        setInstances(&w, ["TRANSLATION": t, "ROTATION": r])
        let inactive = w.accessors.count
        w.accessors.append(["count": Int32.max, "componentType": 5126, "type": "VEC3"])
        w.nodes.append(["mesh": 0, "extensions": [ext: ["attributes": ["TRANSLATION": inactive]]]])
        let payload = try GLTFImporter.payload(from: w.glb(), options: .untrusted)
        XCTAssertEqual(payload.meshes.map(\.positions), [[2, 0, 0, 3, 0, 0, 2, 1, 0], [4, 0, 0, 3, 0, 0, 4, -1, 0]])
    }

    func testSparseTranslationsAndAnimatedRigidBinding() throws {
        var w = triangle()
        let iv = w.view(Data([1]))
        let values = w.floats([5, 0, 0], type: "VEC3")
        let vv = try XCTUnwrap(w.accessors[values]["bufferView"] as? Int)
        let sparse: [String: Any] = ["count": 1, "indices": ["bufferView": iv, "componentType": 5121], "values": ["bufferView": vv]]
        w.accessors.append(["count": 2, "componentType": 5126, "type": "VEC3", "sparse": sparse])
        let t = w.accessors.count - 1
        setInstances(&w, ["TRANSLATION": t])
        let input = w.floats([0, 1], type: "SCALAR", minMax: true)
        let output = w.floats([0, 0, 0, 0, 4, 0], type: "VEC3")
        w.animations = [["samplers": [["input": input, "output": output]], "channels": [["sampler": 0, "target": ["node": 0, "path": "translation"]]]]]
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(payload.meshes.map { $0.positions[0] }, [0, 5])
        XCTAssertEqual(payload.skeleton?.joints.count, 1)
        XCTAssertEqual(payload.animations.count, 1)
        for mesh in payload.meshes {
            XCTAssertEqual(mesh.jointWeights, [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
        }
    }

    func testPackedShortRotationAndCustomOnlyInstances() throws {
        var w = triangle()
        let r = w.uint16([0, 0, 23170, 23170], type: "VEC4")
        w.accessors[r]["componentType"] = 5122
        w.accessors[r]["normalized"] = true
        setInstances(&w, ["ROTATION": r])
        let rotated = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(rotated.meshes[0].positions[4], 1, accuracy: 1e-5)
        let ids = w.uint8([5, 7], type: "SCALAR")
        setInstances(&w, ["_ID": ids])
        let repeated = try GLTFImporter.payload(from: w.gltf())
        XCTAssertEqual(repeated.meshes.count, 2)
        XCTAssertEqual(repeated.meshes[0], repeated.meshes[1])
    }

    func testExpandedBudgetsIncludeEveryPrimitiveAndNode() throws {
        var w = triangle()
        let t = w.floats([1, 0, 0, 2, 0, 0], type: "VEC3")
        setInstances(&w, ["TRANSLATION": t])
        w.meshes[0]["primitives"] = Array(repeating: ["attributes": ["POSITION": 0]], count: 2)
        w.nodes.append(["mesh": 0])
        w.sceneNodes = [0, 1]
        var exact = GLTFImportOptions.untrusted
        exact.limits.maxMeshes = 6
        exact.limits.maxTriangles = 6
        exact.limits.maxVertices = 18
        exact.maxReadComponents = 15
        let data = w.glb()
        XCTAssertEqual(try GLTFImporter.payload(from: data, options: exact).meshes.count, 6)
        let budgets: [WritableKeyPath<GLTFImportOptions, Int>] = [\.limits.maxMeshes, \.limits.maxTriangles, \.limits.maxVertices, \.maxReadComponents]
        for key in budgets {
            var small = exact
            small[keyPath: key] -= 1
            XCTAssertThrowsError(try GLTFImporter.payload(from: data, options: small)) {
                guard case GLTFError.limitExceeded = $0 else { return XCTFail("unexpected \($0)") }
            }
        }
    }

    func testIndexedStripMorphsBeforeInstanceScaleAndChecksExpandedTriangles() throws {
        var w = triangle()
        let delta = w.floats([2, 0, 0, 0, 0, 0, 0, 0, 0], type: "VEC3")
        let indices = w.uint16([0, 1, 2, 0], type: "SCALAR")
        let primitive: [String: Any] = ["attributes": ["POSITION": 0], "mode": 5, "indices": indices, "targets": [["POSITION": delta]]]
        w.meshes = [["primitives": [primitive], "weights": [0.25]]]
        let s = w.floats([2, 1, 1, -3, 1, 1], type: "VEC3")
        setInstances(&w, ["SCALE": s])
        var options = GLTFImportOptions.untrusted
        options.limits.maxTriangles = 4
        let payload = try GLTFImporter.payload(from: w.glb(), options: options)
        XCTAssertEqual(payload.meshes.map { $0.positions[0] }, [1, -1.5])
        XCTAssertEqual(payload.meshes.map(\.indices), [[0, 1, 2, 2, 1, 0], [0, 2, 1, 2, 0, 1]])
        options.limits.maxTriangles = 3
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb(), options: options)) {
            guard case GLTFError.limitExceeded = $0 else { return XCTFail("unexpected \($0)") }
        }
    }

    func testCopiesInARowMatchCopiesImportedAlone() throws {
        let scales: [[Float]] = [[2, 1, 1], [2, 1, 1], [-3, 1, 1], [-3, 1, 1], [2, 1, 1], [2, 1, 0], [2, 1, 0]]
        func copies(_ range: Range<Int>) throws -> [ModelPreviewPayload.Mesh] {
            var w = triangle()
            let cards = w.floats([0, 0, 1, 0, 0, 1], type: "VEC2")
            w.meshes = [["primitives": [["attributes": ["POSITION": 0, "NORMAL": 1, "_CARD": cards]]]]]
            let t = w.floats(range.flatMap { [Float($0), 1, Float(-$0)] }, type: "VEC3"), s = w.floats(range.flatMap { scales[$0] }, type: "VEC3")
            setInstances(&w, ["TRANSLATION": t, "SCALE": s])
            return try GLTFImporter.payload(from: w.glb()).meshes
        }
        let together = try copies(0..<scales.count)
        XCTAssertEqual(together, try scales.indices.flatMap { try copies($0..<$0 + 1) })
        XCTAssertEqual(together.map { $0.indices[1] }, [1, 1, 2, 2, 1, 1, 1])
        XCTAssertNotEqual(together[1].cards, together[2].cards)
    }

    func testHugeImplicitAccessorAndPositionMagnitudeAreBounded() throws {
        var w = triangle()
        let large = w.floats([ModelPreviewPayload.maxPositionMagnitude * 2, 0, 0], type: "VEC3")
        w.accessors.append(["count": Int32.max, "componentType": 5126, "type": "VEC3"])
        for index in [large, w.accessors.count - 1] {
            setInstances(&w, ["TRANSLATION": index])
            XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb(), options: .untrusted)) {
                guard case GLTFError.limitExceeded = $0 else { return XCTFail("unexpected \($0)") }
            }
        }
    }

    func testRejectsMalformedInstanceData() {
        var w = triangle()
        let t = w.floats([1, 0, 0], type: "VEC3")
        let zero = w.floats([0, 0, 0, 0], type: "VEC4")
        let invalid = w.floats([0, .nan, 0], type: "VEC3")
        let unsigned = w.uint8([0, 0, 0, 255], type: "VEC4", normalized: true)
        let signed = w.uint16([0, 0, 0, 32767], type: "VEC4")
        w.accessors[signed]["componentType"] = 5122
        let cases: [[String: Int]] = [[:], ["SCALE": -1], ["TRANSLATION": 99], ["ROTATION": t], ["SCALE": zero], ["ROTATION": zero], ["TRANSLATION": invalid], ["ROTATION": unsigned], ["ROTATION": signed], ["TRANSLATION": t, "SCALE": 0], ["_ID": 0, "SCALE": t], ["POSITION": 0]]
        for attributes in cases {
            setInstances(&w, attributes)
            XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb()), "\(attributes)") {
                guard case GLTFError.malformed = $0 else { return XCTFail("unexpected \($0)") }
            }
        }
    }

    func testRejectsMissingMeshAndSkinnedInstances() {
        var w = triangle()
        setInstances(&w, ["TRANSLATION": 0])
        w.nodes[0]["skin"] = 0
        w.skins = [["joints": [0]]]
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb())) {
            guard case GLTFError.unsupported = $0 else { return XCTFail("unexpected \($0)") }
        }
        w.nodes[0]["skin"] = nil
        w.nodes[0]["mesh"] = nil
        w.nodes.append(["mesh": 0])
        w.sceneNodes = [0, 1]
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb())) {
            guard case GLTFError.malformed = $0 else { return XCTFail("unexpected \($0)") }
        }
    }
}
