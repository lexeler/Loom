import Foundation
@testable import Loom3D
import LoomCore
import LoomSIMD
import XCTest

final class SceneRestPoseTests: XCTestCase {
    private func graph(_ count: Int) throws -> SceneStage {
        let stage = try SceneStage(nodes: "Mesh(.box)")
        let element = try XCTUnwrap(stage.scene.nodes.first?.element)
        stage.scene.nodes = (0..<count).map { i in
            let n = Node3D(element)
            n.id = "n\(i)"
            n.kind = i < 2 ? .group : .mesh
            n.parent = i < 2 ? -1 : i % 2
            n.mesh = i < 2 ? nil : MeshEntry(Primitives.box())
            n.shownPos = F3(Float(i), Float(i % 3), -Float(i) * 0.25)
            n.shownRot = F3(Float(i * 7), Float(i * 11), Float(i))
            n.shownScl = F3(1, Float(i % 3 + 1), 0.5)
            n.size = F3(0.5, 1, 2)
            return n
        }
        stage.scene.ids = Dictionary(uniqueKeysWithValues: stage.scene.nodes.enumerated().map { ($0.element.id, $0.offset) })
        return stage
    }

    private func bits(_ x: F3) -> [UInt32] { [x.x.bitPattern, x.y.bitPattern, x.z.bitPattern] }
    private func bits(_ x: F4) -> [UInt32] { [x.x.bitPattern, x.y.bitPattern, x.z.bitPattern, x.w.bitPattern] }
    private func bits(_ x: M4) -> [UInt32] { bits(x.columns.0) + bits(x.columns.1) + bits(x.columns.2) + bits(x.columns.3) }
    private func snapshot(_ scene: Scene3DModel) -> [[UInt32]] {
        let nodes: [[UInt32]] = scene.nodes.map { n in
            var fields = bits(n.localMatrix)
            fields += bits(n.world)
            fields += bits(n.instance)
            fields += bits(n.lo)
            fields += bits(n.hi)
            fields += [n.shown ? 1 : 0, n.hasBounds ? 1 : 0]
            return fields
        }
        return nodes + [[scene.moving ? 1 : 0, scene.tweening ? 1 : 0, scene.animatingModels ? 1 : 0]]
    }

    func testRestPoseMatchesRecomputationAcrossMutations() throws {
        let cached = try graph(8)
        let fresh = try graph(8)
        let a = cached.scene, b = fresh.scene
        func change(_ update: (Scene3DModel) -> Void) { update(a); update(b) }
        func compare(_ label: String, delta: Double = 0, file: StaticString = #filePath, line: UInt = #line) {
            a.time += delta
            b.time += delta
            for n in b.nodes {
                let position = n.shownPos
                n.shownPos = position
            }
            a.update(dt: Float(delta))
            b.update(dt: Float(delta))
            XCTAssertEqual(snapshot(a), snapshot(b), label, file: file, line: line)
        }

        for _ in 0..<4 { compare("warm rest") }
        change { $0.nodes[0].shownPos += F3(2, 1, -3); $0.nodes[0].shownRot += F3(23, 41, 12) }
        compare("parent movement")
        compare("parent rests again")
        change { $0.nodes[3].size = F3(2, 0.25, 3); $0.nodes[3].shownScl = F3(-1, 0.5, 2) }
        compare("size, reflected scale")
        change { $0.nodes[4].shownPos.x = -0.0 }
        compare("signed zero")
        change { $0.nodes[4].mesh?.update(Primitives.plane()) }
        compare("geometry changes inside the same mesh entry")
        change { $0.nodes[4].mesh = MeshEntry(Primitives.sphere()) }
        compare("new mesh identity")
        change { $0.nodes[0].visible = false; $0.visibilityDirty = true }
        compare("ancestor hidden")
        compare("hidden at rest")
        change { $0.nodes[0].visible = true; $0.nodes[2].visible = false; $0.visibilityDirty = true }
        compare("parent visible, child hidden")
        change { $0.nodes[2].visible = true; $0.nodes[2].parent = 1; $0.visibilityDirty = true }
        compare("reparent")
        change { $0.nodes.swapAt(0, 1); $0.visibilityDirty = true }
        compare("parent index reused by a different group")
        change { $0.nodes[3].moving = true; $0.nodes[3].velocity = F3(1, 0, 2); $0.nodes[3].spin = F3(0, 14, 0) }
        for _ in 0..<4 { compare("moving node", delta: 0.125) }
        change { $0.nodes[3].moving = false; $0.nodes[3].fromPos = $0.nodes[3].shownPos; $0.nodes[3].pos = F3(9, 8, 7); $0.nodes[3].fromRot = $0.nodes[3].shownRot; $0.nodes[3].rot = $0.nodes[3].shownRot; $0.nodes[3].fromScl = $0.nodes[3].shownScl; $0.nodes[3].scl = $0.nodes[3].shownScl; $0.nodes[3].tweenStart = $0.time; $0.nodes[3].tweenDuration = 0.5 }
        for _ in 0..<6 { compare("tween then rest", delta: 0.125) }
        change { $0.nodes[1].driven = true; $0.nodes[1].bodyPos = F3(5, 4, 3) }
        compare("driven parent")
        change { $0.nodes[1].bodyPos = F3(-5, 2, 1) }
        compare("driven parent moves")
        change { $0.nodes[1].physicsBroken = true }
        compare("broken driven parent")
        change { $0.nodes[1].physicsBroken = false; $0.nodes[1].driven = false }
        compare("no longer driven")
        change { scene in
            scene.ids = Dictionary(uniqueKeysWithValues: scene.nodes.enumerated().map { ($0.element.id, $0.offset) })
            scene.hasCrossAttachments = true
            scene.nodes[5].attachTargetId = scene.nodes[2].id
        }
        compare("cross-node attachment")
        change { $0.nodes[2].shownPos += F3(3, -1, 4) }
        compare("attachment target moves")
        change { $0.nodes[5].attachTargetId = ""; $0.hasCrossAttachments = false }
        compare("attachment removed")
        compare("rest after complex bypass")
        change { $0.hasBodies = true }
        compare("scene physics bypass")
        change { $0.hasBodies = false }
        compare("resume ordinary cache")
    }

    func testRepeatedParentMotionAndMostlyMovingRecoveryMatchesRecomputation() throws {
        let cached = try graph(64), fresh = try graph(64)
        let a = cached.scene, b = fresh.scene
        func change(_ update: (Scene3DModel) -> Void) { update(a); update(b) }
        func compare(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
            for n in b.nodes { let position = n.shownPos; n.shownPos = position }
            a.time += 1 / 60
            b.time += 1 / 60
            a.update(dt: 1 / 60)
            b.update(dt: 1 / 60)
            XCTAssertEqual(snapshot(a), snapshot(b), label, file: file, line: line)
        }

        change { scene in
            scene.nodes[2].kind = .group
            scene.nodes[2].mesh = nil
            scene.nodes[2].parent = 0
            for i in stride(from: 4, to: scene.nodes.count, by: 2) { scene.nodes[i].parent = 2 }
        }
        for _ in 0..<4 { compare("warm rest") }
        for frame in 0..<32 {
            change { scene in
                scene.nodes[0].shownPos = F3(Float(frame) * 0.125, -Float(frame), 1)
                scene.nodes[0].shownRot = F3(Float(frame) * 2, Float(frame) * 7, -Float(frame) * 3)
                scene.nodes[2].shownPos = F3(Float(frame) * -0.5, 2, Float(frame) * 0.2)
                scene.nodes[2].shownScl = F3(Float(frame % 5 + 1) * 0.25, 1.25, 0.5)
                if frame == 7 { scene.nodes[8].mesh?.update(Primitives.plane()) }
                if frame == 12 { scene.nodes[4].parent = 1 }
                if frame == 15 { scene.nodes[4].parent = 2 }
                if frame == 17 { scene.nodes[0].visible = false; scene.visibilityDirty = true }
                if frame == 19 { scene.nodes[0].visible = true; scene.visibilityDirty = true }
                if frame == 21 { scene.nodes[6].visible = false; scene.visibilityDirty = true }
                if frame == 23 { scene.nodes[6].visible = true; scene.visibilityDirty = true }
            }
            compare("parent frame \(frame)")
        }
        for _ in 0..<4 { compare("after parent rests") }
        change { scene in
            for n in scene.nodes.dropFirst(2) { n.moving = true; n.velocity = F3(0.1, 0.15, -0.2) }
        }
        for _ in 0..<8 { compare("mostly moving") }
        change { scene in
            for n in scene.nodes.dropFirst(10) { n.moving = false }
        }
        for _ in 0..<8 { compare("mixed recovery") }
        change { scene in
            for n in scene.nodes { n.moving = false }
        }
        for _ in 0..<8 { compare("fully at rest again") }
        change { scene in
            for n in scene.nodes.dropFirst(2) {
                n.fromPos = n.shownPos; n.pos = n.shownPos + F3(2, 1, -3)
                n.fromRot = n.shownRot; n.rot = n.shownRot + F3(11, 4, -7)
                n.fromScl = n.shownScl; n.scl = n.shownScl * 1.25
                n.tweenStart = scene.time; n.tweenDuration = 0.15
            }
        }
        for _ in 0..<5 { compare("mostly tweening") }
        XCTAssertTrue(a.tweening)
        for _ in 0..<10 { compare("tween recovery") }
        XCTAssertFalse(a.tweening)
        for _ in 0..<8 { compare("rest after tweens") }
    }

    func testRetainedSceneMatchesRecomputationAfterRuntimeChanges() throws {
        let source = """
        state pos = 0
        state big = false
        state shown = true
        Scene3D(camera: .ortho(size: 8)) {
            Mesh(.box).position([pos, 0, 0]).size(big ? 2 : 1).visible(shown).id("a")
            Mesh(.sphere).position([2, 0, 0]).id("b")
        }.frame(height: 200)
        """
        let cached = try SceneStage(source), fresh = try SceneStage(source)
        func compare(_ label: String) {
            for n in fresh.scene.nodes { let position = n.shownPos; n.shownPos = position }
            cached.step()
            fresh.step()
            XCTAssertEqual(snapshot(cached.scene), snapshot(fresh.scene), label)
        }
        compare("initial")
        compare("warm")
        let changes: [(String, Value)] = [("pos", .int(3)), ("big", .bool(true)), ("shown", .bool(false)), ("shown", .bool(true)), ("pos", .int(-2))]
        for (name, value) in changes {
            try cached.set(name, value)
            try fresh.set(name, value)
            compare(name)
            compare(name + " at rest")
        }
    }
}
