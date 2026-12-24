import Foundation
@testable import Loom3D
import LoomCompiler
@testable import LoomCore
import LoomSIMD
import XCTest

final class PortableMaterial3DTests: XCTestCase {
    private static let source = """
    shader sides \"\"\"
    LOOM_MATERIAL(sides) {
        float3 tint = surface.local.x < 0 ? float3(1, 0, 0) : loom_color(u.args[0]).rgb;
        float facing = dot(surface.localNormal, float3(0, 0, 1));
        float3 axis = surface.model * float3(1, 0, 0);
        return half4(half3(tint * facing * axis.x), 1);
    }
    \"\"\"
    Scene3D(camera: .ortho(size: 4, position: [0, 0, 10], target: [0, 0, 0]), background: "#000000") {
        Mesh(geometry: ["positions": [-1, -1, 0, -0.2, -1, 0, -0.2, 1, 0, -1, 1, 0, 0.2, -1, 0, 1, -1, 0, 1, 1, 0, 0.2, 1, 0], "indices": [0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7]])
            .material(.shader("sides", args: ["#00FF00"]))
    }.frame(width: 100, height: 100)
    """

    private func draw(_ trust: LoomTrust, _ source: String = source) throws -> SceneDriver3D {
        let document = try LoomCompiler.compile(source, trust: trust)
        let runtime = LoomRuntime(document: document, trust: trust)
        _ = runtime.flush()
        var container: Element? = runtime.root.kind == .scene3D ? runtime.root : nil
        runtime.root.forEachDescendant { if $0.kind == .scene3D { container = $0 } }
        let scene = try XCTUnwrap(container)
        scene.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let driver = SceneDriver3D(trust: trust, materials: SceneDriver3D.materials(in: document))
        driver.sync(scene)
        XCTAssertTrue(driver.draw(width: 100, height: 100))
        return driver
    }

    private func pixel(_ driver: SceneDriver3D, _ x: Int, _ y: Int) -> SIMD4<UInt8> {
        let at = (y * driver.width + x) * 4
        return SIMD4(driver.pixels[at], driver.pixels[at + 1], driver.pixels[at + 2], driver.pixels[at + 3])
    }

    func testLoomShaderMaterialsShadeCustomGeometryOnTheCPUAtEveryTrust() throws {
        for trust in [LoomTrust.untrusted, .user, .app] {
            let driver = try draw(trust)
            XCTAssertEqual(pixel(driver, 35, 50), SIMD4(255, 0, 0, 255), "\(trust)")
            XCTAssertEqual(pixel(driver, 65, 50), SIMD4(0, 255, 0, 255), "\(trust)")
            XCTAssertEqual(pixel(driver, 5, 5), SIMD4(0, 0, 0, 255), "\(trust)")
        }
    }

    func testCustomMaterialReturnsItsOwnColorInMist() throws {
        for shader in [Self.source, Self.source.replacingOccurrences(of: "tint * facing", with: "tint * abs(surface.local.x) * facing")] {
            let wet = shader.replacingOccurrences(of: "Scene3D(", with: "Scene3D(mist: 1, fog: [1, 3], ")
            let clear = try draw(.app, shader)
            let mist = try draw(.app, wet)
            XCTAssertGreaterThan(pixel(clear, 35, 60).x, 50)
            XCTAssertTrue(clear.pixels == mist.pixels)
        }
    }

    func testSpritesDrawBehindAndInFrontOfMeshesOnTheCPU() throws {
        let source = #"""
        shader paint """
        LOOM_INSTANCE(paint) { return half4(half3(instance.args.rgb), 1.0h); }
        """
        shader paintPlace """
        LOOM_PLACE(paintPlace) {
            float4 at = u.args[0];
            return float4x4(float4(u.size.x * at.x, u.size.y * at.y, u.size.y * at.z, 0.0), u.args[1], float4(0.0), float4(1.0, 0.0, 0.0, 0.0));
        }
        """
        Scene3D(camera: .ortho(size: 4, position: [0, 0, 10], target: [0, 0, 0]), background: "clear", shadows: false) {
            Sprites3D("paint", [0.5, 0.5, 0.8, 0], [1, 0, 0, 1], instances: 1, place: "paintPlace", depth: .back)
            Mesh(.box).size([1, 1, 1]).material(.unlit).color("#00FF00")
            Sprites3D("paint", [0.5, 0.5, 0.1, 0], [0, 0, 1, 1], instances: 1, place: "paintPlace", depth: .front)
        }.frame(width: 100, height: 100)
        """#
        for trust in [LoomTrust.user, .app] {
            let driver = try draw(trust, source)
            XCTAssertEqual(pixel(driver, 15, 50), SIMD4(255, 0, 0, 255), "\(trust): the back sprite shows around the mesh")
            XCTAssertEqual(pixel(driver, 42, 50), SIMD4(0, 255, 0, 255), "\(trust): the mesh covers the back sprite")
            XCTAssertEqual(pixel(driver, 50, 50), SIMD4(0, 0, 255, 255), "\(trust): the front sprite covers the mesh")
            XCTAssertEqual(pixel(driver, 2, 2), SIMD4(0, 0, 0, 0), "\(trust)")
        }
    }

    func testASpriteColourAboveItsAlphaAddsLightToTheMesh() throws {
        let source = #"""
        shader glow """
        LOOM_INSTANCE(glow) { return half4(half3(instance.args.rgb), 0.2h); }
        """
        shader glowPlace """
        LOOM_PLACE(glowPlace) {
            float4 at = u.args[0];
            return float4x4(float4(u.size.x * at.x, u.size.y * at.y, u.size.y * at.z, 0.0), u.args[1], float4(0.0), float4(1.0, 0.0, 0.0, 0.0));
        }
        """
        Scene3D(camera: .ortho(size: 4, position: [0, 0, 10], target: [0, 0, 0]), background: "clear", shadows: false) {
            Mesh(.box).size([1, 1, 1]).material(.unlit).color("#00FF00")
            Sprites3D("glow", [0.5, 0.5, 0.3, 0], [0.6, 0.4, 0.2, 1], instances: 1, place: "glowPlace", depth: .front)
        }.frame(width: 100, height: 100)
        """#
        let driver = try draw(.app, source)
        XCTAssertEqual(pixel(driver, 50, 50), SIMD4(153, 255, 51, 255))
    }

    func testCameraShiftMovesThePictureWithoutChangingItsPerspective() throws {
        func scene(_ shift: String) -> String {
            """
            Scene3D(camera: .perspective(fov: 40, position: [0, 0, 6], target: [0, 0, 0]\(shift)), background: "#000000") {
                Light(.ambient, intensity: 1)
                Mesh(geometry: ["positions": [-0.4, -0.4, 0, 0.4, -0.4, 0, 0.4, 0.4, 0, -0.4, 0.4, 0], "indices": [0, 1, 2, 0, 2, 3]]).material(.unlit("#FFFFFF"))
            }.frame(width: 100, height: 100)
            """
        }
        func rows(_ driver: SceneDriver3D, at x: Int) -> [Int] { (0 ..< 100).filter { pixel(driver, x, $0).x > 128 } }
        func columns(_ driver: SceneDriver3D, at y: Int) -> [Int] { (0 ..< 100).filter { pixel(driver, $0, y).x > 128 } }
        let centred = try draw(.user, scene(""))
        let raised = try draw(.user, scene(", shift: [0.2, 0.5]"))
        let lit = rows(centred, at: 50), up = rows(raised, at: 60)
        XCTAssertFalse(lit.isEmpty)
        XCTAssertEqual(up.count, lit.count)
        XCTAssertEqual(try XCTUnwrap(lit.first) - XCTUnwrap(up.first), 25)
        let wide = columns(centred, at: 50), moved = columns(raised, at: 25)
        XCTAssertEqual(moved.count, wide.count)
        XCTAssertEqual(try XCTUnwrap(moved.first) - XCTUnwrap(wide.first), 10)
    }

    func testCustomGeometryIsValidatedAndCached() throws {
        XCTAssertNil(CustomMesh3D.data(.record(LoomRecord(["positions": .list([.int(0), .int(0)])]))))
        XCTAssertNil(CustomMesh3D.data(.record(LoomRecord(["positions": .list((0 ..< 9).map { .int($0) }), "indices": .list([.int(0), .int(1), .int(9)])]))))
        XCTAssertNil(CustomMesh3D.data(.record(LoomRecord(["positions": .list((0 ..< 9).map { .int($0) }), "normals": .list([.int(0)])]))))
        XCTAssertNil(CustomMesh3D.data(.record(LoomRecord(["positions": .list([.double(.infinity)] + (0 ..< 8).map { .int($0) })]))))
        let triangle = Value.record(LoomRecord(["positions": .list([0, 0, 0, 1, 0, 0, 0, 1, 0].map { .int($0) }), "colors": .list([1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1].map { .int($0) })]))
        let data = try XCTUnwrap(CustomMesh3D.data(triangle))
        XCTAssertEqual(data.triangles, 1)
        XCTAssertEqual(data.vertices[0].color, 0xFF00_00FF)
        XCTAssertEqual(MeshEntry.unpackedNormal(data.vertices[0].normal).z, 1, accuracy: 0.01)
        XCTAssertTrue(MeshLibrary.custom(triangle) === MeshLibrary.custom(triangle))
    }

    func testConstantGeometryIsPackedOnceAndDecodesToTheSameMesh() throws {
        let triangle = Value.record(LoomRecord(["positions": .list([0, 0, 0, 1, 0, 0, 0, 1, 0].map { .int($0) }), "normals": .list([0, 0, 1, 0, 0, 1, 0, 0, 1].map { .int($0) }), "colors": .list([1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1].map { .int($0) }), "indices": .list([0, 1, 2].map { .int($0) })]))
        let packed = try XCTUnwrap(LoomMeshGeometry(triangle)).packed
        XCTAssertEqual(LoomMeshGeometry(.string(packed)), LoomMeshGeometry(triangle))
        XCTAssertEqual(try XCTUnwrap(CustomMesh3D.data(.string(packed))).vertices, try XCTUnwrap(CustomMesh3D.data(triangle)).vertices)
        XCTAssertNil(LoomMeshGeometry(.string("loom.mesh1:AAAA")))
        XCTAssertNil(LoomMeshGeometry(.string(String(packed.dropLast(8)))))
        XCTAssertNil(LoomMeshGeometry(.string("other:" + packed)))
        var generator = SystemRandomNumberGenerator()
        for length in stride(from: 16, through: 160, by: 4) {
            let bytes = (0 ..< length).map { _ in UInt8.random(in: 0 ... 255, using: &generator) }
            if let mesh = LoomMeshGeometry(.string("loom.mesh1:" + Data(bytes).base64EncodedString())) {
                XCTAssertTrue((mesh.positions + (mesh.normals ?? []) + (mesh.colors ?? [])).allSatisfy(\.isFinite))
                _ = CustomMesh3D.data(.string(mesh.packed))
            }
        }
        let document = try LoomCompiler.compile("Scene3D { Mesh(geometry: [\"positions\": [0, 0, 0, 1, 0, 0, 0, 1, 0]]) }", trust: .user)
        XCTAssertTrue(String(describing: document).contains("loom.mesh1:"))
        XCTAssertFalse(String(describing: document).contains("positions"))
    }

    func testMeshGeometryTakesOnlyItsKeys() {
        XCTAssertThrowsError(try LoomCompiler.compile("Scene3D { Mesh(geometry: [\"points\": [1]]) }"))
    }
}
