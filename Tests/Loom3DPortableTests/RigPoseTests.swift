@testable import Loom3D
import LoomModelPayload
import LoomSIMD
import XCTest

struct RandomRig3D {
    enum Shape: CaseIterable { case deep, wide, forest }

    struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func value(_ range: ClosedRange<Float>) -> Float {
            range.lowerBound + Float(next() >> 40) / 16_777_216 * (range.upperBound - range.lowerBound)
        }

        mutating func index(_ count: Int) -> Int { Int(next() % UInt64(count)) }

        mutating func rotation(_ angle: Float) -> F4 {
            let axis = simd_normalize(F3(value(-1 ... 1), value(-1 ... 1), 0.3))
            return simd_quatf(angle: value(-angle ... angle), axis: axis).vector
        }
    }

    enum Modifier: CaseIterable { case springs, feet, look, locomotion, layers }

    let asset: Model3DAsset
    let player: AnimationPlayer3D
    let rig: CharacterRig3D
    private var random: Random
    private var position = F3.zero

    init(seed: UInt64, shape: Shape, count: Int = 40, modifiers: Set<Modifier>, uniformScale: Bool = false) throws {
        var random = Random(state: seed)
        var parents = [Int](repeating: -1, count: count)
        for i in 1 ..< count {
            switch shape {
            case .deep: parents[i] = random.index(8) == 0 ? random.index(i) : i - 1
            case .wide: parents[i] = random.index(min(i, 6))
            case .forest: parents[i] = random.index(6) == 0 ? -1 : max(0, i - 1 - random.index(3))
            }
        }
        var place = Array(0 ..< count)
        for i in stride(from: count - 1, to: 0, by: -1) { place.swapAt(i, random.index(i + 1)) }
        var joints = [ModelPreviewPayload.Joint](repeating: .init(name: "", parentIndex: -1), count: count)
        for i in 0 ..< count {
            let scale = uniformScale ? F3(repeating: 1) : F3(random.value(0.7 ... 1.4), random.value(0.7 ... 1.4), random.value(0.7 ... 1.4))
            joints[place[i]] = .init(
                name: "j\(i)", parentIndex: parents[i] < 0 ? -1 : Int32(place[parents[i]]),
                bindTranslation: F3(random.value(-0.2 ... 0.2), random.value(0.05 ... 0.3), random.value(-0.2 ... 0.2)),
                bindRotation: random.rotation(0.6), bindScale: scale
            )
        }
        func ancestors(_ i: Int) -> [Int] {
            var list = [i]
            while let last = list.last, parents[last] >= 0 { list.append(parents[last]) }
            return list
        }
        func names(_ list: some Sequence<Int>) -> [String] { list.map { "j\($0)" } }
        var clips: [ModelPreviewPayload.AnimationClip] = []
        for name in ["walk", "run", "idle"] {
            var tracks: [ModelPreviewPayload.AnimationTrack] = []
            let grids: [[Float]] = [[0, 0.25, 0.5, 1], [0, 0.35, 0.8, 1], [0.1, 0.4, 0.9], [0.3]]
            for i in 0 ..< count where random.index(5) > 0 {
                let times = grids[random.index(grids.count)]
                var translations: [Float] = [], rotations: [Float] = [], scales: [Float] = []
                for _ in times {
                    let bind = joints[place[i]].bindTranslation, q = random.rotation(0.8)
                    translations += [bind.x + random.value(-0.02 ... 0.02), bind.y, bind.z]
                    rotations += [q.x, q.y, q.z, q.w]
                    scales += [random.value(0.8 ... 1.2), 1, 1]
                }
                tracks.append(.init(
                    jointIndex: UInt32(place[i]), times: times,
                    translations: uniformScale || random.index(3) > 0 ? [] : translations,
                    rotations: rotations, scales: uniformScale || random.index(3) > 0 ? [] : scales
                ))
            }
            clips.append(.init(name: name, duration: 1, tracks: tracks))
        }
        asset = try Model3DAsset(id: "random", payload: .init(
            meshes: [.init(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)],
            materials: [], textures: [], skeleton: .init(joints: joints), animations: clips
        ))
        var spec = RigSpec()
        let paths = (0 ..< count).map(ancestors).filter { $0.count > 2 }
        if modifiers.contains(.springs) {
            for _ in 0 ..< 4 {
                let path = paths[random.index(paths.count)].prefix(2 + random.index(RigSpec.maxChainJoints - 1))
                spec.springs.append(RigSpring(joints: names(path.reversed()), wind: F3(random.value(-1 ... 1), 0, 0)))
            }
        }
        if modifiers.contains(.feet) { spec.footIK = RigFootIK(feet: names((0 ..< 2).map { _ in paths[random.index(paths.count)][0] })) }
        if modifiers.contains(.look) {
            let path = paths[random.index(paths.count)]
            spec.lookAt = RigLookAt(point: F3(3, 1, 2), joints: names(path.prefix(3)), eyes: names([path[0], random.index(count)]))
        }
        if modifiers.contains(.locomotion) {
            spec.locomotion = RigLocomotion(walk: "walk", run: "run", idle: "idle", leanJoint: "j\(paths[random.index(paths.count)][1])", face: true)
        }
        player = AnimationPlayer3D(asset: asset)
        rig = CharacterRig3D(spec: spec)
        rig.probe = { x, z, _, _ in .init(height: 0.1 * sin(3 * x) + 0.05 * z, normal: simd_normalize(F3(-0.3 * cos(3 * x), 1, -0.05))) }
        rig.lookTarget = F3(3, 1, 2)
        player.rig = rig
        player.play(clip: "idle")
        if modifiers.contains(.layers) { player.setLayers([.init(clip: "walk", weight: 0.4, joint: "j1"), .init(clip: "run", weight: 0.3, additive: true)]) }
        self.random = random
    }

    mutating func step(_ dt: Float) {
        position += F3(random.value(1 ... 4), random.value(-0.2 ... 0.2), random.value(-1 ... 3)) * dt
        var instance = M3D.tqs(position, simd_quatf(angle: position.x, axis: F3(0, 1, 0)), F3(repeating: 1.1))
        instance.columns.3.w = 1
        player.advance(dt: dt)
        rig.step(node: RigNode3D(instance: instance, position: position), player: player, dt: dt, docClip: nil)
    }

    static let steps: [Float] = [1.0 / 60, 1.0 / 60, 0, 1.0 / 240, 1.0 / 30, 0.2, 1.0 / 144, 0.7, 1.0 / 60, 1.0 / 60]
}

final class RigPoseTests: XCTestCase {
    private func bits(_ matrices: [M4]) -> [UInt32] {
        matrices.flatMap { m in (0 ..< 16).map { m[$0 / 4][$0 % 4].bitPattern } }
    }

    private func composed(_ player: AnimationPlayer3D) throws -> [M4] {
        let skeleton = try XCTUnwrap(player.asset.skeleton)
        var poses = [M4](repeating: M3D.identity, count: skeleton.joints.count)
        for j in skeleton.order {
            let parent = skeleton.joints[j].parentIndex
            let local = M3D.tqs(player.localT[j], simd_quatf(vector: player.localR[j]), player.localS[j])
            poses[j] = parent >= 0 ? poses[parent] * local : local
        }
        return poses
    }

    func testEveryModifierLeavesTheWorldPoseOfEveryJoint() throws {
        let all = RandomRig3D.Modifier.allCases
        for modifiers in all.map({ Set([$0]) }) + [Set(all)] {
            for shape in RandomRig3D.Shape.allCases {
                for seed: UInt64 in 1 ... 6 {
                    var random = try RandomRig3D(seed: seed, shape: shape, modifiers: modifiers)
                    let skeleton = try XCTUnwrap(random.asset.skeleton)
                    for (frame, dt) in RandomRig3D.steps.enumerated() {
                        random.step(dt)
                        let expected = try composed(random.player)
                        XCTAssertEqual(bits(random.player.globalPose), bits(expected), "\(modifiers) \(shape) \(seed) \(frame)")
                        let skin = expected.indices.map { expected[$0] * skeleton.joints[$0].inverseBindMatrix }
                        XCTAssertEqual(bits(random.player.skinMatrices), bits(skin), "\(modifiers) \(shape) \(seed) \(frame)")
                    }
                }
            }
        }
    }

    func testEachSpringLinkPointsAtItsTail() throws {
        for shape in RandomRig3D.Shape.allCases {
            for seed: UInt64 in 1 ... 12 {
                var random = try RandomRig3D(seed: seed, shape: shape, modifiers: [.springs], uniformScale: true)
                for (frame, dt) in RandomRig3D.steps.enumerated() {
                    random.step(dt)
                    let chain = try XCTUnwrap(random.rig.chains.last)
                    XCTAssertGreaterThan(chain.tails.count, 0)
                    for (k, tail) in chain.tails.enumerated() where dt == 0 || (dt > 1.0 / 120 && dt < 0.5) {
                        let end = RigMath.point(random.rig.instance, RigMath.translation(random.player.globalPose[chain.joints[k + 1]]))
                        XCTAssertLessThan(simd_distance(end, tail), 2e-3, "\(shape) \(seed) \(frame) \(k)")
                    }
                }
            }
        }
    }

    func testSubtreesHoldEachJointWithItsDescendants() throws {
        for shape in RandomRig3D.Shape.allCases {
            let asset = try RandomRig3D(seed: 7, shape: shape, modifiers: []).asset
            let joints = try XCTUnwrap(asset.skeleton).joints
            for j in joints.indices {
                let inside = joints.indices.filter { i in
                    var i = i
                    while i >= 0, i != j { i = joints[i].parentIndex }
                    return i == j
                }
                XCTAssertEqual(asset.subtree(of: j).sorted(), inside)
                XCTAssertEqual(asset.subtree(of: j).first, j)
            }
        }
    }

    func testSkeletonsWithACycleOrAMissingParentAreRefused() {
        for parents: [Int32] in [[0], [1, 0], [-1, 5], [-2], [1, 2, 0]] {
            let joints = parents.enumerated().map { ModelPreviewPayload.Joint(name: "j\($0.offset)", parentIndex: $0.element) }
            let mesh = ModelPreviewPayload.Mesh(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)
            XCTAssertThrowsError(try Model3DAsset(id: "bad", payload: .init(meshes: [mesh], materials: [], textures: [], skeleton: .init(joints: joints))), "\(parents)")
        }
    }
}
