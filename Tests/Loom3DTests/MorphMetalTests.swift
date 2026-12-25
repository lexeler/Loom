import AppKit
import LoomCompiler
@testable import LoomCore
import LoomModelPayload
import LoomUI
import Metal
import simd
import XCTest
@testable import Loom3D

final class MorphMetalTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    private func face(skinned: Bool) -> ModelPreviewPayload {
        let side = 24
        var positions: [Float] = [], normals: [Float] = [], indices: [UInt32] = [], moves: [Float] = [], turns: [Float] = []
        for y in 0 ... side {
            for x in 0 ... side {
                let u = Float(x) / Float(side) * 2 - 1, v = Float(y) / Float(side) * 2 - 1
                let height = cos(u * .pi / 2) * cos(v * .pi / 2)
                let slope = SIMD3(sin(u * .pi / 2) * cos(v * .pi / 2), cos(u * .pi / 2) * sin(v * .pi / 2), 0) * (.pi / 2)
                positions += [u, v, 0]
                normals += [0, 0, 1]
                moves += [0, 0, height]
                turns += [slope.x, slope.y, 0]
            }
        }
        for y in 0 ..< side {
            for x in 0 ..< side {
                let a = UInt32(y * (side + 1) + x), b = a + UInt32(side) + 1
                indices += [a, a + 1, b + 1, a, b + 1, b]
            }
        }
        let count = positions.count / 3
        let mesh = ModelPreviewPayload.Mesh(positions: positions, normals: normals, texcoords: [], indices: indices, material: 0,
                                            jointIndices: skinned ? [UInt16](repeating: 0, count: count * 4) : [],
                                            jointWeights: skinned ? (0 ..< count * 4).map { $0 % 4 == 0 ? 1 : 0 } : [],
                                            morphTargets: [.init(positions: moves, normals: turns)], morphWeights: [0])
        let material = ModelPreviewPayload.Material(color: SIMD4(0.8, 0.7, 0.6, 1), metalness: 0, roughness: 0.6, texture: -1, lighting: .physicallyBased, isDoubleSided: true)
        return ModelPreviewPayload(meshes: [mesh], materials: [material], textures: [], skeleton: skinned ? .init(joints: [.init(name: "root", parentIndex: -1)]) : nil,
                                   morphClips: [.init(name: "breathe", duration: 1, tracks: [.init(meshIndex: 0, times: [0, 1], weights: [0, 1])])])
    }

    private func pictures(_ source: String, _ asset: Model3DAsset, side: CGFloat = 160) throws -> (metal: [UInt8], portable: [UInt8]) {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: side, height: side), trust: .app)
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self))
        guard let still = plugin.still() else { throw XCTSkip("Metal is unavailable") }
        defer { still.removeFromSuperlayer() }
        let contents = try XCTUnwrap(still.contents) as! CGImage
        var metal = [UInt8](try XCTUnwrap(contents.dataProvider?.data) as Data)
        for i in stride(from: 0, to: metal.count, by: 4) { metal.swapAt(i, i + 2) }
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app), driver = SceneDriver3D(trust: .app)
        driver.scene.modelResolver = { _, _ in asset }
        _ = runtime.flush()
        var found = runtime.root.kind == .scene3D ? runtime.root : nil
        runtime.root.forEachDescendant { if $0.kind == .scene3D { found = $0 } }
        let container = try XCTUnwrap(found)
        container.frame = CGRect(x: 0, y: 0, width: side, height: side)
        driver.sync(container)
        XCTAssertTrue(driver.draw(width: contents.width, height: contents.height))
        XCTAssertEqual(metal.count, driver.pixels.count)
        return (metal, driver.pixels)
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        zip(a, b).reduce(0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(max(1, a.count))
    }

    func testMorphedModelsMatchTheProcessorRendererWithTheirShadows() throws {
        for skinned in [false, true] {
            let name = "morph-metal-\(skinned)"
            Loom3D.registerModel(name: name, payload: face(skinned: skinned))
            let asset = try Model3DAsset(id: name, payload: face(skinned: skinned))
            defer { Loom3D.unregisterModel(name: name) }
            func source(_ left: Double, _ right: Double) -> String {
                """
                Scene3D(camera: .ortho(size: 5, position: [3, 4, 6], target: [0, 0, 0]), background: "#203040", shadows: true) {
                    Light(.ambient, intensity: 0.4)
                    Light(.directional, intensity: 0.9, direction: [-1, -0.6, -0.5])
                    Model("\(name)").position([-1.1, 0, 0]).play("breathe", loop: false).time(\(left)).speed(0)
                    Model("\(name)").position([1.1, 0, 0]).play("breathe", loop: false).time(\(right)).speed(0)
                    Mesh(.box).size([6, 4, 0.2]).position([0, 0, -0.4]).material(.lambert("#90a0b0"))
                }.frame(width: 160, height: 160)
                """
            }
            let flat = try pictures(source(0, 0), asset), bent = try pictures(source(1, 0.4), asset), swapped = try pictures(source(0.4, 1), asset)
            for (name, both) in [("flat", flat), ("bent", bent), ("swapped", swapped)] { XCTAssertLessThan(difference(both.metal, both.portable), 0.1, name) }
            XCTAssertGreaterThan(difference(bent.metal, flat.metal), 3)
            XCTAssertGreaterThan(difference(bent.metal, swapped.metal), 1)
        }
    }

    func testLinearScenesMorphInBothRenderers() throws {
        let name = "morph-metal-linear"
        Loom3D.registerModel(name: name, payload: face(skinned: false))
        defer { Loom3D.unregisterModel(name: name) }
        let asset = try Model3DAsset(id: name, payload: face(skinned: false))
        func both(_ time: Double) throws -> (metal: [UInt8], portable: [UInt8]) {
            try pictures("""
            Scene3D(camera: .ortho(size: 3, position: [3, 4, 6], target: [0, 0, 0]), background: "#203040", shadows: false, linear: true) {
                Light(.ambient, intensity: 0.4)
                Light(.point, intensity: 6).position([-2, 2, 2])
                Model("\(name)").play("breathe", loop: false).time(\(time)).speed(0)
            }.frame(width: 160, height: 160)
            """, asset)
        }
        let flat = try both(0), bent = try both(1)
        for (name, both) in [("flat", flat), ("bent", bent)] { XCTAssertLessThan(difference(both.metal, both.portable), 0.5, name) }
        XCTAssertGreaterThan(difference(bent.metal, flat.metal), 1)
        XCTAssertGreaterThan(difference(bent.portable, flat.portable), 1)
    }
}
