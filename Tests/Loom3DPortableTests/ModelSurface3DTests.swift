@testable import Loom3D
import LoomCompiler
@testable import LoomCore
import LoomModelPayload
import XCTest

final class ModelSurface3DTests: XCTestCase {
    private typealias Payload = ModelPreviewPayload
    private let driver = SceneDriver3D(trust: .app)

    private func quad(z: Float, side: Float = 1, material: Int32, flipped: Bool = false, reach: Float = 1) -> Payload.Mesh {
        Payload.Mesh(positions: [-side, -side, z, side, -side, z, side, side, z, -side, side, z], normals: [0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1],
                     texcoords: [0, 0, reach, 0, reach, 1, 0, 1], indices: flipped ? [2, 1, 0, 3, 2, 0] : [0, 1, 2, 0, 2, 3], material: material)
    }

    private func paint(_ color: SIMD4<Float>, texture: Int32 = -1, doubleSided: Bool = false, coverage: Payload.Coverage = .opaque,
                       wrap: Payload.Wrap = .init(), emission: Payload.Emission = .init(), lighting: Payload.Lighting = .constant) -> Payload.Material {
        Payload.Material(color: color, metalness: 0, roughness: 1, texture: texture, lighting: lighting, isDoubleSided: doubleSided,
                         coverage: coverage, wrap: wrap, emission: emission)
    }

    private func draw(_ meshes: [Payload.Mesh], _ materials: [Payload.Material], _ pixels: [UInt8] = [], modifiers: String = "", ambient: Double = 0) throws {
        let textures = pixels.isEmpty ? [] : [Payload.Texture(width: pixels.count / 4, height: 1, pixels: Data(pixels))]
        let asset = try Model3DAsset(id: "model", payload: Payload(meshes: meshes, materials: materials, textures: textures))
        driver.scene.modelResolver = { _, _ in asset }
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        Scene3D(camera: .ortho(size: 4, position: [0, 0, 5], target: [0, 0, 0]), background: "#0000ff", shadows: false) {
            Light(.ambient, intensity: \(ambient))
            Light(.directional, intensity: 0, direction: [0, 0, -1])
            Model("model")\(modifiers)
        }.frame(width: 100, height: 100)
        """), trust: .app)
        _ = runtime.flush()
        var scene = runtime.root.kind == .scene3D ? runtime.root : nil
        runtime.root.forEachDescendant { if $0.kind == .scene3D { scene = $0 } }
        let container = try XCTUnwrap(scene)
        container.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        driver.sync(container)
        XCTAssertTrue(driver.draw(width: 100, height: 100))
    }

    private func pixel(_ x: Int, _ y: Int = 50) -> [UInt8] {
        let at = (y * driver.width + x) * 4
        return Array(driver.pixels[at..<at + 4])
    }

    private func assertPixel(_ x: Int, _ color: [Int], accuracy: Int = 2, line: UInt = #line) {
        for (part, wanted) in zip(pixel(x), color) { XCTAssertEqual(Int(part), wanted, accuracy: accuracy, "\(pixel(x))", line: line) }
    }

    func testACutoutLeavesHolesWhereItsTextureIsClear() throws {
        let pixels: [UInt8] = [255, 0, 0, 255, 0, 0, 0, 0]
        try draw([quad(z: 0, material: 0)], [paint([1, 1, 1, 1], texture: 0, coverage: .mask(cutoff: 0.5))], pixels)
        assertPixel(38, [255, 0, 0, 255])
        assertPixel(62, [0, 0, 255, 255])
        try draw([quad(z: 0, material: 0)], [paint([1, 1, 1, 1], texture: 0)], pixels)
        assertPixel(62, [0, 0, 0, 255])
    }

    func testAnEdgeOfACutoutKeepsTheColorOfItsTexture() throws {
        try draw([quad(z: 0, material: 0)], [paint([1, 1, 1, 1], texture: 0, coverage: .mask(cutoff: 0.1))], [255, 0, 0, 255, 0, 0, 0, 0])
        assertPixel(52, [255, 0, 0, 255])
    }

    func testBlendedSurfacesMixWithWhatIsBehindThemInAnyOrder() throws {
        let red = paint([1, 0, 0, 0.5], coverage: .blend), green = paint([0, 1, 0, 0.5], coverage: .blend), white = paint([1, 1, 1, 1])
        for meshes in [[quad(z: 1, material: 0), quad(z: 0, material: 1)], [quad(z: 0, material: 1), quad(z: 1, material: 0)]] {
            try draw(meshes, [red, green, white])
            assertPixel(50, [128, 64, 64, 255])
            try draw(meshes + [quad(z: 0.5, material: 2)], [red, green, white])
            assertPixel(50, [255, 128, 128, 255])
        }
    }

    func testTheBackOfABlendedSurfaceIsDrawnOnlyWhenItHasTwoSides() throws {
        try draw([quad(z: 0, material: 0, flipped: true)], [paint([1, 0, 0, 0.5], coverage: .blend)])
        assertPixel(50, [0, 0, 255, 255])
        try draw([quad(z: 0, material: 0, flipped: true)], [paint([1, 0, 0, 0.5], doubleSided: true, coverage: .blend)])
        assertPixel(50, [128, 0, 128, 255])
        try draw([quad(z: 0, material: 0)], [paint([1, 0, 0, 0.5], doubleSided: true, coverage: .blend)])
        assertPixel(50, [128, 0, 128, 255])
    }

    func testEmissionShinesWithoutLight() throws {
        let pixels: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 255]
        try draw([quad(z: 0, material: 0)], [paint([1, 1, 1, 1], lighting: .physicallyBased)])
        assertPixel(50, [0, 0, 0, 255])
        try draw([quad(z: 0, material: 0)], [paint([1, 1, 1, 1], emission: .init(color: [1, 0.5, 0], texture: 0), lighting: .physicallyBased)], pixels)
        assertPixel(28, [255, 128, 0, 255])
        assertPixel(72, [0, 0, 0, 255])
        try draw([quad(z: 0, material: 0)], [paint([1, 1, 1, 1], emission: .init(color: [0, 0.5, 0]), lighting: .lambert)])
        assertPixel(50, [0, 128, 0, 255])
    }

    func testVertexColorsTintTheMaterial() throws {
        var mesh = quad(z: 0, material: 0)
        mesh.colors = [255, 0, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 255, 0, 0, 255]
        try draw([mesh], [paint([1, 0.5, 1, 1])])
        assertPixel(27, [245, 5, 0, 255], accuracy: 8)
        assertPixel(50, [128, 64, 0, 255], accuracy: 4)
        mesh.colors = [UInt8](repeating: 128, count: 16)
        try draw([mesh], [paint([1, 0, 0, 1], coverage: .blend)])
        assertPixel(50, [64, 0, 127, 255])
        try draw([mesh], [paint([1, 0, 0, 1], coverage: .mask(cutoff: 0.6))])
        assertPixel(50, [0, 0, 255, 255])
    }

    func testTexturesClampAndMirror() throws {
        let pixels: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255]
        for (wrap, color) in [(Payload.Wrap.Mode.repeat, [255, 0, 0, 255]), (.clamp, [0, 255, 0, 255]), (.mirror, [0, 255, 0, 255])] {
            try draw([quad(z: 0, material: 0, reach: 2)], [paint([1, 1, 1, 1], texture: 0, wrap: .init(u: wrap))], pixels)
            assertPixel(56, color, accuracy: 6)
        }
        try draw([quad(z: 0, material: 0, reach: 2)], [paint([1, 1, 1, 1], texture: 0, wrap: .init(u: .mirror))], pixels)
        assertPixel(70, [255, 0, 0, 255], accuracy: 6)
    }

    func testOnlyTheNearestSixteenLayersAreBlended() throws {
        let layers = (0..<3000).map { quad(z: Float($0) / 1500, side: 1.99, material: 0) }
        try draw(layers, [paint([1, 0, 0, 0.05], coverage: .blend)])
        assertPixel(50, [143, 0, 112, 255], accuracy: 12)
    }
}
