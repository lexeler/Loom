import Foundation
@testable import Loom3D
import LoomModelPayload
import XCTest

final class Morph3DTests: XCTestCase {
    private typealias Payload = ModelPreviewPayload

    private func mesh(rest: [Float] = [0], targets: [Payload.MorphTarget]? = nil, joint: UInt16? = nil) -> Payload.Mesh {
        Payload.Mesh(
            positions: [0, 0, 1, 1, 0, 0, 0, 1, 0], normals: [0, 0, 1, 0, 0, 1, 0, 0, 1], texcoords: [], indices: [0, 1, 2], material: -1,
            jointIndices: joint.map { j in (0 ..< 12).map { $0 % 4 == 0 ? j : 0 } } ?? [],
            jointWeights: joint == nil ? [] : (0 ..< 12).map { $0 % 4 == 0 ? 1 : 0 },
            morphTargets: targets ?? rest.map { _ in .init(positions: [0, 0, 2, 0, 0, 0, 0, 0, 0]) }, morphWeights: rest
        )
    }

    private func clip(_ name: String, _ weights: [Float], duration: Float = 1, mesh: UInt32 = 0) -> Payload.MorphClip {
        clip(name, [0], weights, duration: duration, mesh: mesh)
    }

    private func clip(_ name: String, _ times: [Float], _ weights: [Float], duration: Float = 1, mesh: UInt32 = 0) -> Payload.MorphClip {
        .init(name: name, duration: duration, tracks: [.init(meshIndex: mesh, times: times, weights: weights)])
    }

    private func payload(_ clips: [Payload.MorphClip], meshes: [Payload.Mesh]? = nil, joints: [String] = [], animations: [Payload.AnimationClip] = []) -> Payload {
        Payload(
            meshes: meshes ?? [mesh()], materials: [], textures: [],
            skeleton: joints.isEmpty ? nil : .init(joints: joints.map { .init(name: $0, parentIndex: -1) }),
            animations: animations, morphClips: clips
        )
    }

    private func player(_ payload: Payload) throws -> AnimationPlayer3D {
        AnimationPlayer3D(asset: try Model3DAsset(id: "morph", payload: payload))
    }

    private func check(_ player: AnimationPlayer3D, _ expected: [Float], submesh: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        player.ensureEvaluated()
        let weights = Array(player.morphWeights(submesh: submesh))
        XCTAssertEqual(weights.count, expected.count, file: file, line: line)
        for (a, b) in zip(weights, expected) { XCTAssertEqual(a, b, accuracy: 1e-5, file: file, line: line) }
    }

    func testWeightsInterpolateAndClampOutsideTheKeys() throws {
        let player = try player(payload([clip("smile", [1, 3], [0, 10, 4, 20], duration: 4)], meshes: [mesh(rest: [0, 0])]))
        player.play(clip: "smile", loop: false)
        for (time, weights): (Float, [Float]) in [(-5, [0, 10]), (0, [0, 10]), (1, [0, 10]), (2, [2, 15]), (2.5, [3, 17.5]), (3, [4, 20]), (99, [4, 20])] {
            player.setTime(time)
            check(player, weights)
        }
    }

    func testWeightsLoop() throws {
        let player = try player(payload([clip("smile", [0, 2], [0, 1], duration: 2)]))
        player.play(clip: "smile")
        player.setTime(2.5)
        check(player, [0.25])
        player.setTime(-0.5)
        check(player, [0.75])
        player.setTime(0)
        player.advance(dt: 5)
        check(player, [0.5])
    }

    func testCrossfadesStartFromTheCurrentWeights() throws {
        let player = try player(payload([clip("open", [1]), clip("shut", [0]), clip("half", [0.25])]))
        player.play(clip: "open")
        check(player, [1])
        player.play(clip: "shut", blend: 1)
        player.advance(dt: 0.25)
        check(player, [0.75])
        player.play(clip: "half", blend: 1)
        check(player, [0.75])
        player.advance(dt: 0.5)
        check(player, [0.5])
        player.advance(dt: 0.6)
        check(player, [0.25])
    }

    func testClipsWithoutATrackReturnToTheRestWeights() throws {
        let player = try player(payload([clip("one", [1]), clip("two", [0.5], mesh: 1)], meshes: [mesh(rest: [0.2]), mesh(rest: [0.4])]))
        check(player, [0.2])
        player.play(clip: "one")
        check(player, [1])
        check(player, [0.4], submesh: 1)
        player.play(clip: "two")
        check(player, [0.2])
        check(player, [0.5], submesh: 1)
        XCTAssertTrue(player.morphWeights(submesh: 2).isEmpty)
        XCTAssertTrue(player.morphWeights(submesh: -1).isEmpty)
    }

    func testLayersMixAndAdd() throws {
        let clips = [clip("base", [0.5]), clip("shut", [0]), clip("nod", [0, 1], [0.2, 0.6])]
        let player = try player(payload(clips))
        player.play(clip: "base")
        player.setLayers([.init(clip: "shut", weight: 0.5)])
        check(player, [0.25])
        player.setLayers([.init(clip: "shut", weight: 1)])
        check(player, [0])
        player.setLayers([.init(clip: "nod", weight: 0.5, additive: true)])
        check(player, [0.5])
        player.advance(dt: 0.5)
        check(player, [0.6])
        player.setLayers([.init(clip: "shut", joint: "nobody")])
        check(player, [0.5])
    }

    func testJointLayersOnlyMoveMeshesBelowTheJoint() throws {
        let both = Payload.MorphClip(name: "smile", duration: 1, tracks: [
            .init(meshIndex: 0, times: [0], weights: [1]), .init(meshIndex: 1, times: [0], weights: [1]),
        ])
        let player = try player(payload([both], meshes: [mesh(joint: 0), mesh(joint: 1)], joints: ["foot", "head"]))
        player.setLayers([.init(clip: "smile", joint: "head")])
        check(player, [0])
        check(player, [1], submesh: 1)
    }

    func testMorphClipsJoinTheJointClipOfTheSameName() throws {
        let walk = Payload.AnimationClip(name: "walk", duration: 1, tracks: [.init(jointIndex: 0, times: [0, 1], translations: [0, 0, 0, 1, 0, 0])])
        let player = try player(payload([clip("walk", [0, 2], [0, 1], duration: 2)], meshes: [mesh(joint: 0)], joints: ["root"], animations: [walk]))
        XCTAssertEqual(player.asset.clips.map(\.duration), [2])
        player.play(clip: "walk")
        player.setTime(1.5)
        check(player, [0.75])
        XCTAssertEqual(player.globalPose[0].columns.3.x, 1)
    }

    func testDeltasMovePositionsAndNormalsFromTheRestShape() throws {
        let targets: [Payload.MorphTarget] = [
            .init(positions: [0, 0, 2, 0, 0, 0, 0, 0, 0]),
            .init(positions: [0, 0, 1, 3, 0, 0, 0, 0, 0], normals: [0, 0, 0, 0, 1, 0, 0, 0, 0]),
        ]
        let sub = try Model3DAsset(id: "face", payload: payload([], meshes: [mesh(rest: [0.5, 0], targets: targets)])).submeshes[0]
        let morph = try XCTUnwrap(sub.morph)
        XCTAssertEqual(morph.targets.map(\.vertices), [[0], [0, 1]])
        var out: [ModelVertex3D] = []
        XCTAssertFalse(morph.apply([0.5, 0], to: sub.vertices, into: &out))
        XCTAssertFalse(morph.apply([1], to: sub.vertices, into: &out))
        XCTAssertTrue(out.isEmpty)
        for _ in 0 ..< 2 {
            XCTAssertTrue(morph.apply([1, 1], to: sub.vertices, into: &out))
            XCTAssertEqual(out.map(\.pz), [3, 0, 0])
            XCTAssertEqual(out.map(\.px), [0, 4, 0])
            XCTAssertEqual(out[1].ny, Float(0.5).squareRoot(), accuracy: 1e-6)
            XCTAssertEqual(out[1].nz, Float(0.5).squareRoot(), accuracy: 1e-6)
            XCTAssertEqual(out.map(\.nz)[2], 1)
        }
        XCTAssertTrue(morph.apply([0, 0], to: sub.vertices, into: &out))
        XCTAssertEqual(out.map(\.pz), [0, 0, 0])
        XCTAssertEqual(out.map(\.px), [0, 1, 0])
        XCTAssertEqual(out.map(\.nz), [1, 1, 1])
    }

    func testMeshesWithoutTargetsHaveNoMorph() throws {
        let asset = try Model3DAsset(id: "plain", payload: payload([], meshes: [mesh(rest: [])]))
        XCTAssertNil(asset.submeshes[0].morph)
        XCTAssertTrue(AnimationPlayer3D(asset: asset).morphWeights(submesh: 0).isEmpty)
    }

    private func full() -> Payload {
        let bent = mesh(rest: [0.5, 0], targets: [
            .init(positions: [0, 0, 2, 0, 0, 0, 0, 0, 0]),
            .init(positions: [0, 0, 1, 3, 0, 0, 0, 0, 0], normals: [0, 0, 0, 0, 1, 0, 0, 0, 0]),
        ], joint: 0)
        let still = Payload.Mesh(positions: mesh().positions, normals: [], texcoords: [], indices: [0, 1, 2], material: -1, name: "still")
        let turned = Payload.Mesh(positions: mesh().positions, normals: mesh().normals, texcoords: [], indices: [2, 1, 0], material: -1,
                                  morphTargets: [.init(normals: [1, 0, 0, 0, 0, 0, 0, 0, 0]), .init()], morphWeights: [0, 1])
        let wave = Payload.AnimationClip(name: "wave", duration: 1, tracks: [.init(jointIndex: 0, times: [0], translations: [1, 0, 0])])
        let tracks: [Payload.MorphTrack] = [.init(meshIndex: 0, times: [0, 0.5], weights: [0, 1, 1, 0]), .init(meshIndex: 2, times: [0], weights: [1, 0])]
        return payload([.init(name: "wave", duration: 0.5, tracks: tracks), clip("blink", [1, 1])],
                       meshes: [bent, still, turned], joints: ["root"], animations: [wave])
    }

    func testMorphsSurviveEncoding() throws {
        for value in [full(), payload([]), payload([clip("smile", [0, 1], [0, 1])])] {
            let data = value.encoded()
            XCTAssertEqual(data.count, value.estimatedEncodedBytes())
            XCTAssertEqual(data[data.startIndex + 4], UInt8(Payload.versionSurfaces))
            let read = try Payload.decode(data, limits: .standard)
            XCTAssertEqual(read, value)
            XCTAssertEqual(read.encoded(), data)
        }
        let plain = payload([], meshes: [mesh(rest: [])])
        XCTAssertFalse(plain.requiresVersion3)
        XCTAssertEqual(plain.encoded()[4], UInt8(Payload.version))
    }

    func testRejectsDamagedMorphBytes() throws {
        let data = full().encoded()
        for count in 0 ..< data.count { XCTAssertThrowsError(try Payload.decode(data.prefix(count), limits: .standard), "\(count)") }
        XCTAssertThrowsError(try Payload.decode(data + [0], limits: .standard))
        var older = data
        older[4] = UInt8(Payload.versionSkinned)
        XCTAssertThrowsError(try Payload.decode(older, limits: .standard))
        for at in 8 ..< data.count - 3 {
            for word: UInt32 in [0xFFFF_FFFF, 0x7FFF_FFFF, 0x7FC0_0000, 0] {
                var damaged = data
                for k in 0 ..< 4 { damaged[at + k] = UInt8(truncatingIfNeeded: word >> (8 * UInt32(k))) }
                guard let read = try? Payload.decode(damaged, limits: .standard) else { continue }
                XCTAssertEqual(try? Payload.decode(read.encoded(), limits: .standard), read, "\(at) \(word)")
            }
        }
    }

    func testBoundsCoverTheWholeMotion() throws {
        let clips = [clip("out", [0, 1], [0, 3]), clip("back", [0, 1], [-2, 0])]
        for joint: UInt16? in [nil, 0] {
            let joints = joint == nil ? [] : ["root"]
            let asset = try Model3DAsset(id: "face", payload: payload(clips, meshes: [mesh(joint: joint)], joints: joints))
            XCTAssertLessThanOrEqual(asset.lo.z, -3)
            XCTAssertGreaterThanOrEqual(asset.hi.z, 7)
            XCTAssertEqual(asset.submeshes[0].lo.z, -3)
            XCTAssertEqual(asset.submeshes[0].hi.z, 7)
            XCTAssertEqual(asset.submeshes[0].hi.x, 1)
        }
        let still = try Model3DAsset(id: "face", payload: payload([clip("rest", [0])]))
        XCTAssertEqual(still.hi.z, 1)
    }

    func testMorphedVerticesAreKeptUntilTheWeightsChange() throws {
        let player = try player(payload([clip("smile", [0, 1], [0, 1])]))
        XCTAssertNil(player.morphed(submesh: 0))
        player.play(clip: "smile", loop: false)
        XCTAssertFalse(player.isMorphed)
        player.setTime(0.5)
        XCTAssertTrue(player.isMorphed)
        let first = try XCTUnwrap(player.morphed(submesh: 0))
        XCTAssertEqual(first.vertices.map(\.pz), [2, 0, 0])
        let kept = MorphUpload()
        first.upload = kept
        XCTAssertTrue(player.morphed(submesh: 0)?.upload === kept)
        player.setTime(1)
        XCTAssertEqual(player.morphed(submesh: 0)?.vertices.map(\.pz), [3, 0, 0])
        XCTAssertNil(first.upload)
        XCTAssertNil(player.morphed(submesh: 1))
        XCTAssertNil(player.morphed(submesh: -1))
        XCTAssertEqual(player.asset.submeshes[0].vertices.map(\.pz), [1, 0, 0])
    }

    func testRejectsInvalidMorphs() {
        let good = clip("smile", [0, 1], [0, 1])
        XCTAssertNoThrow(try payload([good]).validate(limits: .standard))
        let track = good.tracks[0]
        let bad: [(String, Payload)] = [
            ("weights without targets", payload([], meshes: [mesh(rest: [0], targets: [])])),
            ("short deltas", payload([], meshes: [mesh(targets: [.init(positions: [1, 2, 3])])])),
            ("short normals", payload([], meshes: [mesh(targets: [.init(normals: [1, 2, 3])])])),
            ("nan delta", payload([], meshes: [mesh(targets: [.init(positions: [.nan, 0, 0, 0, 0, 0, 0, 0, 0])])])),
            ("nan rest", payload([], meshes: [mesh(rest: [.nan])])),
            ("mesh out of range", payload([clip("smile", [1], mesh: 1)])),
            ("mesh without targets", payload([good], meshes: [mesh(rest: [])])),
            ("two tracks of a mesh", payload([.init(name: "smile", duration: 1, tracks: [track, track])])),
            ("no tracks", payload([.init(name: "smile", duration: 1, tracks: [])])),
            ("same names", payload([good, good])),
            ("no name", payload([clip("", [1])])),
            ("no keys", payload([clip("smile", [], [])])),
            ("uneven weights", payload([clip("smile", [0, 1], [0, 1, 0])])),
            ("huge weight", payload([clip("smile", [Payload.maxMorphWeight * 2])])),
            ("infinite weight", payload([clip("smile", [.infinity])])),
            ("decreasing times", payload([clip("smile", [1, 0], [0, 1])])),
            ("nan time", payload([clip("smile", [.nan], [0])])),
            ("late key", payload([clip("smile", [0, 2], [0, 1])])),
            ("nan duration", payload([clip("smile", [1], duration: .nan)])),
        ]
        for (what, payload) in bad {
            XCTAssertThrowsError(try payload.validate(limits: .standard), what) { XCTAssertEqual($0 as? ModelPreviewPayloadError, .malformed, what) }
        }
        var limits = ModelPreviewLimits.standard
        limits.maxTotalKeyframes = 1
        XCTAssertThrowsError(try payload([good]).validate(limits: limits)) { XCTAssertEqual($0 as? ModelPreviewPayloadError, .limitExceeded) }
        let big = payload([good], meshes: [mesh(rest: [Float](repeating: 0, count: 64))])
        limits = .standard
        limits.maxPayloadBytes = 1024
        XCTAssertThrowsError(try big.validate(limits: limits)) { XCTAssertEqual($0 as? ModelPreviewPayloadError, .limitExceeded) }
        let many = payload([], meshes: [mesh(rest: [Float](repeating: 0, count: 65), targets: (0 ..< 65).map { _ in .init() })])
        XCTAssertThrowsError(try many.validate(limits: .standard)) { XCTAssertEqual($0 as? ModelPreviewPayloadError, .limitExceeded) }
        XCTAssertThrowsError(try Payload.decode(many.encoded(), limits: .standard)) { XCTAssertEqual($0 as? ModelPreviewPayloadError, .limitExceeded) }
    }
}

private final class MorphUpload: ModelUpload3D {}
