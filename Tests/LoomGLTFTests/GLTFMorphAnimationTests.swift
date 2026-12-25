import Loom3D
import LoomGLTF
import LoomModelPayload
import XCTest

final class GLTFMorphAnimationTests: XCTestCase {
    private func morphed(targets: [[Float]] = [[0, 0, 2, 0, 0, 0, 0, 0, 0]], normals: [Float]? = nil, weights: [Float]? = nil, node: [String: Any] = [:]) -> GLTFWriter {
        var w = GLTFWriter()
        var attributes = ["POSITION": w.floats([0, 0, 0, 1, 0, 0, 0, 1, 0], type: "VEC3", minMax: true)]
        if normals != nil { attributes["NORMAL"] = w.floats([0, 0, 1, 0, 0, 1, 0, 0, 1], type: "VEC3") }
        let list = targets.map { deltas -> [String: Int] in
            var target = ["POSITION": w.floats(deltas, type: "VEC3")]
            if let normals { target["NORMAL"] = w.floats(normals, type: "VEC3") }
            return target
        }
        w.meshes = [["primitives": [["attributes": attributes, "targets": list]]]]
        if let weights { w.meshes[0]["weights"] = weights.map(Double.init) }
        w.nodes = [node.merging(["mesh": 0]) { $1 }]
        w.sceneNodes = [0]
        return w
    }

    private func animate(_ w: inout GLTFWriter, _ times: [Float], _ weights: [Float], _ interpolation: String = "LINEAR", node: Int = 0, name: String = "blink") {
        let input = w.floats(times, type: "SCALAR"), output = w.floats(weights, type: "SCALAR")
        w.animations.append([
            "name": name,
            "samplers": [["input": input, "output": output, "interpolation": interpolation]],
            "channels": [["sampler": 0, "target": ["node": node, "path": "weights"]]],
        ])
    }

    private func track(_ w: GLTFWriter) throws -> ModelPreviewPayload.MorphTrack {
        try XCTUnwrap(GLTFImporter.payload(from: w.glb()).morphClips.first?.tracks.first)
    }

    private func assertEqual(_ a: [Float], _ b: [Float], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, file: file, line: line)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 1e-5, file: file, line: line) }
    }

    private func isMalformed(_ w: GLTFWriter, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb()), what, file: file, line: line) {
            guard case GLTFError.malformed = $0 else { return XCTFail("\(what): unexpected \($0)", file: file, line: line) }
        }
    }

    private func isLimited(_ w: GLTFWriter, _ options: GLTFImportOptions = .standard, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try GLTFImporter.payload(from: w.glb(), options: options), file: file, line: line) {
            guard case GLTFError.limitExceeded = $0 else { return XCTFail("unexpected \($0)", file: file, line: line) }
        }
    }

    func testLinearWeightsKeepEveryTarget() throws {
        var w = morphed(targets: [[0, 0, 2, 0, 0, 0, 0, 0, 0], [0, 0, 0, 3, 0, 0, 0, 0, 0]])
        animate(&w, [0, 1], [0, 1, 0.5, 0.25])
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(payload.morphClips, [.init(name: "blink", duration: 1, tracks: [.init(meshIndex: 0, times: [0, 1], weights: [0, 1, 0.5, 0.25])])])
        XCTAssertEqual(payload.meshes[0].morphTargets.map(\.positions), [[0, 0, 2, 0, 0, 0, 0, 0, 0], [0, 0, 0, 3, 0, 0, 0, 0, 0]])
        XCTAssertEqual(payload.meshes[0].morphWeights, [0, 0])
        XCTAssertTrue(payload.animations.isEmpty)
        let player = AnimationPlayer3D(asset: try Model3DAsset(id: "blink", payload: payload))
        player.play(clip: "blink", loop: false)
        player.setTime(0.5)
        player.evaluatePose()
        assertEqual(Array(player.morphWeights(submesh: 0)), [0.25, 0.625])
    }

    func testStepWeightsHoldUntilTheNextKey() throws {
        var w = morphed()
        animate(&w, [0, 1], [0.25, 0.75], "STEP")
        let track = try track(w)
        assertEqual(track.times, [0, 0.9999, 1])
        XCTAssertEqual(track.weights, [0.25, 0.25, 0.75])
    }

    func testCubicWeightsScaleTangentsByTheKeyInterval() throws {
        var w = morphed(targets: [[0, 0, 2, 0, 0, 0, 0, 0, 0], [0, 0, 0, 3, 0, 0, 0, 0, 0]])
        animate(&w, [0, 2], [9, 9, 0, 0, 1, 0, 0, -1, 1, 0, 9, 9], "CUBICSPLINE")
        let track = try track(w)
        let expected: [Float: [Float]] = [0: [0, 0], 0.5: [0.4375, 0.09375], 1: [0.75, 0.25], 1.5: [0.9375, 0.28125], 2: [1, 0]]
        for (time, weights) in expected {
            let key = try XCTUnwrap(track.times.firstIndex(of: time), "\(time)")
            assertEqual(Array(track.weights[key * 2 ..< key * 2 + 2]), weights)
        }
    }

    func testNormalizedIntegerWeightsAreRead() throws {
        var w = morphed()
        animate(&w, [0, 1], [0, 0])
        let output = w.uint8([0, 255], type: "SCALAR", normalized: true)
        w.animations[0]["samplers"] = [["input": 2, "output": output]]
        XCTAssertEqual(try track(w).weights, [0, 1])
    }

    func testStaticMorphsStayBaked() throws {
        let still = try GLTFImporter.payload(from: morphed(weights: [0.5]).glb())
        XCTAssertEqual(still.meshes[0].positions, [0, 0, 1, 1, 0, 0, 0, 1, 0])
        XCTAssertTrue(still.meshes[0].morphTargets.isEmpty)
        XCTAssertTrue(still.meshes[0].morphWeights.isEmpty)
        XCTAssertTrue(still.morphClips.isEmpty)
        var w = morphed(weights: [0.5])
        animate(&w, [0, 1], [0, 1])
        var moving = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(moving.meshes[0].morphWeights, [0.5])
        XCTAssertFalse(still.requiresVersion3)
        XCTAssertEqual(try ModelPreviewPayload.decode(moving.encoded(), limits: .standard), moving)
        moving.meshes[0].morphTargets = []
        moving.meshes[0].morphWeights = []
        moving.morphClips = []
        XCTAssertEqual(moving, still)
    }

    func testOnlyTheAnimatedNodeOfASharedMeshKeepsTargets() throws {
        var w = morphed(weights: [0.5])
        w.nodes.append(["mesh": 0, "weights": [1]])
        w.sceneNodes = [0, 1]
        animate(&w, [0, 1], [0, 1], node: 1)
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(payload.meshes.map(\.morphTargets.count), [0, 1])
        XCTAssertEqual(payload.meshes.map { $0.positions[2] }, [1, 2])
        XCTAssertEqual(payload.meshes[1].morphWeights, [1])
        XCTAssertEqual(payload.morphClips[0].tracks.map(\.meshIndex), [1])
    }

    func testNodeTransformsBakeIntoTheDeltas() throws {
        let turn: [Float] = [1, 0, 0, 0, 0, 0, 0, 0, 0]
        for (scale, move, normal): ([Double], [Float], [Float]) in [([2, 1, 1], [2, 0, 0], [0.5, 0, 0]), ([-1, 1, 1], [-1, 0, 0], [-1, 0, 0])] {
            var w = morphed(targets: [[1, 0, 0, 0, 0, 0, 0, 0, 0]], normals: turn, node: ["scale": scale])
            animate(&w, [0, 1], [0, 1])
            let mesh = try GLTFImporter.payload(from: w.glb()).meshes[0]
            assertEqual(Array(mesh.normals[0 ..< 3]), [0, 0, 1])
            assertEqual(Array(mesh.morphTargets[0].positions[0 ..< 3]), move)
            assertEqual(Array(mesh.morphTargets[0].normals[0 ..< 3]), normal)
        }
    }

    func testEveryInstanceGetsItsOwnTrack() throws {
        var w = morphed()
        let scale = w.floats([1, 1, 1, 1, 1, 3], type: "VEC3")
        w.nodes[0]["extensions"] = ["EXT_mesh_gpu_instancing": ["attributes": ["SCALE": scale]]]
        animate(&w, [0, 1], [0, 1])
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(payload.meshes.map { $0.morphTargets[0].positions[2] }, [2, 6])
        XCTAssertEqual(payload.morphClips[0].tracks.map(\.meshIndex), [0, 1])
    }

    func testInstancesThatShareATurnKeepTheirDeltas() throws {
        var w = morphed(targets: [[1, 0, 0, 0, 0, 0, 0, 0, 0]], normals: [1, 0, 0, 0, 0, 0, 0, 0, 0])
        let scale = w.floats([-2, 1, 1, -2, 1, 1, 1, 1, 1], type: "VEC3"), place = w.floats([0, 0, 0, 5, 0, 0, 9, 0, 0], type: "VEC3")
        w.nodes[0]["extensions"] = ["EXT_mesh_gpu_instancing": ["attributes": ["SCALE": scale, "TRANSLATION": place]]]
        animate(&w, [0, 1], [0, 1])
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(payload.meshes.map { $0.positions[0] }, [0, 5, 9])
        XCTAssertEqual(payload.meshes.map { $0.morphTargets[0].positions[0] }, [-2, -2, 1])
        XCTAssertEqual(payload.meshes.map { $0.morphTargets[0].normals[0] }, [-0.5, -0.5, 1])
        XCTAssertEqual(payload.meshes[0].indices, payload.meshes[1].indices)
        XCTAssertEqual(payload.morphClips[0].tracks.map(\.meshIndex), [0, 1, 2])
    }

    func testMorphClipsShareNamesWithTheirJointClips() throws {
        var w = morphed()
        animate(&w, [0, 2], [0, 1], name: "a")
        animate(&w, [0, 1], [1, 0], name: "a")
        let input = w.floats([0, 1], type: "SCALAR"), moves = w.floats([0, 0, 0, 1, 0, 0], type: "VEC3")
        var samplers = try XCTUnwrap(w.animations[0]["samplers"] as? [[String: Any]])
        var channels = try XCTUnwrap(w.animations[0]["channels"] as? [[String: Any]])
        samplers.append(["input": input, "output": moves])
        channels.append(["sampler": 1, "target": ["node": 0, "path": "translation"]])
        w.animations[0]["samplers"] = samplers
        w.animations[0]["channels"] = channels
        let payload = try GLTFImporter.payload(from: w.glb())
        XCTAssertEqual(payload.animations.map(\.name), ["a"])
        XCTAssertEqual(payload.animations.map(\.duration), [1])
        XCTAssertEqual(payload.morphClips.map(\.name), ["a", "a_2"])
        let asset = try Model3DAsset(id: "a", payload: payload)
        XCTAssertEqual(asset.clips.map(\.name), ["a", "a_2"])
        XCTAssertEqual(asset.clips.map(\.duration), [2, 1])
    }

    func testRejectsMalformedWeightSamplers() {
        let bad: [(String, [Float], [Float], String)] = [
            ("short output", [0, 1], [0], "LINEAR"), ("long output", [0, 1], [0, 1, 0], "LINEAR"),
            ("cubic without tangents", [0, 1], [0, 1], "CUBICSPLINE"), ("decreasing times", [1, 0], [0, 1], "LINEAR"),
            ("negative time", [-1, 0], [0, 1], "LINEAR"), ("nan time", [0, .nan], [0, 1], "LINEAR"),
            ("nan weight", [0, 1], [0, .nan], "STEP"), ("unknown interpolation", [0, 1], [0, 1], "SMOOTH"),
        ]
        for (what, times, weights, interpolation) in bad {
            var w = morphed()
            animate(&w, times, weights, interpolation)
            isMalformed(w, what)
        }
        var vector = morphed()
        animate(&vector, [0, 1], [0, 1])
        let pair = vector.floats([0, 1, 0, 1], type: "VEC2")
        vector.animations[0]["samplers"] = [["input": 2, "output": pair]]
        isMalformed(vector, "vector output")
    }

    func testRejectsMalformedTargetsOfAnimatedMeshes() {
        var short = morphed(targets: [[0, 0, 1]])
        animate(&short, [0, 1], [0, 1])
        isMalformed(short, "short target")
        var missing = morphed()
        missing.meshes = [["primitives": [["attributes": ["POSITION": 0], "targets": [["POSITION": 99]]]]]]
        animate(&missing, [0, 1], [0, 1])
        isMalformed(missing, "missing accessor")
        var uneven = morphed()
        uneven.meshes = [["primitives": [
            ["attributes": ["POSITION": 0], "targets": [["POSITION": 1]]],
            ["attributes": ["POSITION": 0], "targets": [["POSITION": 1], ["POSITION": 1]]],
        ]]]
        animate(&uneven, [0, 1], [0, 1])
        isMalformed(uneven, "uneven primitives")
    }

    func testWeightsOfNodesWithoutTargetsAreIgnored() throws {
        var w = morphed()
        w.nodes.append([:])
        w.sceneNodes = [0, 1]
        animate(&w, [0, 1], [0, 1], node: 1)
        XCTAssertTrue(try GLTFImporter.payload(from: w.glb()).morphClips.isEmpty)
    }

    func testMorphDataIsBounded() throws {
        var w = morphed()
        animate(&w, [0, 1], [0, 1])
        var options = GLTFImportOptions.standard
        options.maxMorphBytes = 9 * 4 + 2 * 2 * 4
        XCTAssertEqual(try GLTFImporter.payload(from: w.glb(), options: options).morphClips.count, 1)
        options.maxMorphBytes -= 1
        isLimited(w, options)
        options = .standard
        options.limits.maxTotalKeyframes = 1
        isLimited(w, options)
        var heavy = morphed()
        animate(&heavy, [0, 1], [0, ModelPreviewPayload.maxMorphWeight * 2])
        isLimited(heavy)
        var many = morphed()
        many.meshes = [["primitives": [["attributes": ["POSITION": 0], "targets": Array(repeating: ["POSITION": 1], count: 65)]]]]
        animate(&many, [0, 1], [Float](repeating: 0, count: 130))
        isMalformed(many, "too many targets")
    }
}
