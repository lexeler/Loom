import AppKit
import LoomCompiler
@testable import LoomCore
import LoomGLTF
import LoomModelPayload
import LoomUI
import Metal
import XCTest
@testable import Loom3D

final class SurfaceMapMetalTests: XCTestCase {
    private static let wide = 512, high = 256

    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    private func bricks() throws -> (color: Data, relief: Data, finish: Data) {
        let wide = Self.wide, high = Self.high
        func brick(_ x: Int, _ y: Int) -> (height: Double, tone: Int) {
            let row = (y + high) % high / 32, across = (x + wide + row % 2 * 32) % wide
            let edge = min(across % 64, 63 - across % 64, (y + high) % high % 32, 31 - (y + high) % high % 32)
            return (min(1, Double(edge) / 6), (across / 64 * 7 + row * 13) % 5)
        }
        var color: [UInt8] = [], relief: [UInt8] = [], finish: [UInt8] = []
        for y in 0 ..< high {
            for x in 0 ..< wide {
                let (height, tone) = brick(x, y), mortar = height < 0.3
                color += mortar ? [150, 145, 135, 255] : [UInt8(150 + tone * 16), UInt8(70 + tone * 10), 60, 255]
                let dx = (brick(x - 1, y).height - brick(x + 1, y).height) * 1.5, dy = (brick(x, y + 1).height - brick(x, y - 1).height) * 1.5
                let length = (dx * dx + dy * dy + 1).squareRoot()
                for slope in [dx, dy, 1] {
                    let level: Double = (slope / length * 0.5 + 0.5) * 255
                    relief.append(UInt8(level.rounded()))
                }
                relief.append(255)
                let roughness: UInt8 = mortar ? 255 : UInt8(70 + tone * 30), metal: UInt8 = tone == 0 && !mortar ? 255 : 0
                finish += [UInt8(90 + height * 165), roughness, metal, 255]
            }
        }
        func png(_ pixels: [UInt8]) throws -> Data { Data(try XCTUnwrap(LoomPortablePNG.encodeRGBA(width: wide, height: high, pixels: pixels))) }
        return (try png(color), try png(relief), try png(finish))
    }

    private func globe(maps: Bool, mirrored: Bool) throws -> ModelPreviewPayload {
        var positions: [Float] = [], normals: [Float] = [], coordinates: [Float] = [], indices: [UInt32] = []
        for y in 0 ... 24 {
            for x in 0 ... 48 {
                let a = Float(x) / 48 * 2 * .pi, b = Float(y) / 24 * .pi
                let p = [sin(b) * sin(a), cos(b), sin(b) * cos(a)]
                positions += p
                normals += p
                coordinates += [mirrored ? 1 - Float(x) / 48 : Float(x) / 48, Float(y) / 24]
            }
        }
        for y in 0 ..< 24 {
            for x in 0 ..< 48 {
                let a = UInt32(y * 49 + x), b = a + 49
                indices += [a, b, b + 1, a, b + 1, a + 1]
            }
        }
        let images = try bricks()
        var writer = GLTFWriter()
        let attributes = ["POSITION": writer.floats(positions, type: "VEC3", minMax: true), "NORMAL": writer.floats(normals, type: "VEC3"), "TEXCOORD_0": writer.floats(coordinates, type: "VEC2")]
        let faces = writer.uint32(indices, type: "SCALAR")
        let color = writer.image(png: images.color)
        var gloss: [String: Any] = ["baseColorTexture": ["index": color], "roughnessFactor": 0.6, "metallicFactor": 0]
        var material: [String: Any] = [:]
        if maps {
            let relief = writer.image(png: images.relief), finish = writer.image(png: images.finish)
            gloss.merge(["metallicRoughnessTexture": ["index": finish], "roughnessFactor": 1, "metallicFactor": 1]) { $1 }
            material = ["normalTexture": ["index": relief], "occlusionTexture": ["index": finish]]
        }
        material["pbrMetallicRoughness"] = gloss
        writer.materials = [material]
        writer.meshes = [["primitives": [["attributes": attributes, "indices": faces, "material": 0]]]]
        writer.nodes = [["mesh": 0]]
        writer.sceneNodes = [0]
        return try GLTFImporter.payload(from: writer.glb())
    }

    private func pictures(_ asset: Model3DAsset, _ name: String, distance: Double, linear: Bool, side: CGFloat = 160) throws -> (metal: [UInt8], portable: [UInt8]) {
        let source = """
        Scene3D(camera: .perspective(fov: 30, position: [0, 0.6, \(distance)], target: [0, 0, 0]), background: "#203040", \(linear ? "linear" : "shadows"): true) {
            Light(.ambient, intensity: 0.35)
            Light(.directional, intensity: 1, direction: [-0.7, -0.6, -0.5])
            Model("\(name)").rotation([0.3, 0.8, 0.2])
        }.frame(width: \(Int(side)), height: \(Int(side)))
        """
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

    func testImportedMapsLookTheSameInBothRenderers() throws {
        for (linear, mirrored) in [(false, false), (false, true), (true, false), (true, true)] {
            for distance in [2.6, 5, 14] {
                var shown: [[UInt8]] = []
                for maps in [false, true] {
                    let name = "globe-\(linear)-\(mirrored)-\(maps)", payload = try globe(maps: maps, mirrored: mirrored)
                    XCTAssertEqual(payload.textures.count, maps ? 3 : 1)
                    Loom3D.registerModel(name: name, payload: payload)
                    defer { Loom3D.unregisterModel(name: name) }
                    let both = try pictures(try Model3DAsset(id: name, payload: payload), name, distance: distance, linear: linear)
                    XCTAssertLessThan(difference(both.metal, both.portable), 1, "\(name) from \(distance)")
                    shown.append(both.metal)
                }
                XCTAssertGreaterThan(difference(shown[0], shown[1]), distance > 10 ? 0.2 : 3)
            }
        }
    }
}
