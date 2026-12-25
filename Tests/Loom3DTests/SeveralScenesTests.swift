import AppKit
import Metal
import XCTest
import simd
@testable import Loom3D
@testable import LoomUI
import LoomCompiler
import LoomCore

final class SeveralScenesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Loom3D.install()
    }

    static let farmAndTool = """
    state taps = ""
    state seen = ""
    state showTool = true
    state ticks = 0
    on tap3d(id, x, y, z) { taps = taps + "[" + id + "]" }
    on hover3d(id, x, y, z) { seen = seen + "[" + id + "]" }
    on tick(dt) { ticks += 1 }
    ZStack(alignment: .topLeading) {
        Scene3D(camera: .perspective(fov: 40, position: [0, 6, 8], target: [0, 0, 0]), background: "#203040", shadows: false) {
            Light(.ambient, intensity: 1)
            Mesh(.plane).size([20, 1, 20]).color("#707070").id("ground")
            Mesh(.box).size([2, 2, 2]).color("#ff0000").id("barn")
        }.frame(width: 400, height: 300)
        if showTool {
            Scene3D(camera: .ortho(size: 2, position: [0, 0, 5], target: [0, 0, 0]), shadows: false) {
                Light(.ambient, intensity: 1)
                Mesh(.box).size([1, 1, 1]).color("#00ff00").id("tool")
            }.frame(width: 120, height: 120).offset(x: 260, y: 160)
        }
    }.frame(width: 400, height: 300)
    """

    func hosted(_ source: String) throws -> (LoomView, NSWindow, LoomScenePlugin) {
        let doc = try LoomCompiler.compile(source)
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), trust: .app)
        let window = SnapshotWindow(hosting: view)
        view.startSources()
        view.updateNow()
        return (view, window, try XCTUnwrap(view.plugin(LoomScenePlugin.self)))
    }

    func testTheScenesOfAViewAskTheLoaderOnceAndShowTheModelWhenItArrives() throws {
        var asked: [String] = [], answer: ((Data?) -> Void)?
        Loom3D.modelLoader = { asked.append($0); answer = $1 }
        defer { Loom3D.modelLoader = nil }
        let scene = #"Scene3D(camera: .perspective) { Model("loaded.glb").id("hero") }.frame(width: 200, height: 200)"#
        let (view, window, plugin) = try hosted("HStack { \(scene) \(scene) }")
        let scenes = [plugin] + plugin.extras
        XCTAssertEqual(scenes.count, 2)
        XCTAssertEqual(asked, ["loaded.glb"])
        for scene in scenes { XCTAssertNil(try XCTUnwrap(scene.scene.node("hero")).modelAsset) }
        try XCTUnwrap(answer)(DemoCharacter3D.payload().encoded())
        let arrived = expectation(description: "the model arrives")
        DispatchQueue.main.async { arrived.fulfill() }
        wait(for: [arrived], timeout: 5)
        for scene in scenes { XCTAssertNotNil(try XCTUnwrap(scene.scene.node("hero")).modelAsset) }
        XCTAssertEqual(asked.count, 1)
        withExtendedLifetime((view, window)) {}
    }

    func pixels(_ plugin: LoomScenePlugin, _ size: CGSize) throws -> (pixels: [UInt8], width: Int, height: Int)? {
        guard let renderer = plugin.renderer else { return nil }
        let width = Int(size.width * 2), height = Int(size.height * 2)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(renderer.metal.device.makeTexture(descriptor: descriptor))
        plugin.render(dt: 0, snapshot: texture)
        renderer.waitIdle()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return (bytes, width, height)
    }

    func pixel(_ image: (pixels: [UInt8], width: Int, height: Int), _ x: Int, _ y: Int) -> SIMD4<Int> {
        let i = (y * image.width + x) * 4
        return SIMD4(Int(image.pixels[i + 2]), Int(image.pixels[i + 1]), Int(image.pixels[i]), Int(image.pixels[i + 3]))
    }

    func testOnlyDocumentsWithSeveralScenesGetExtraScenes() throws {
        XCTAssertFalse(LoomScenePlugin.hostsSeveralScenes(try LoomCompiler.compile("Scene3D(shadows: false) { Mesh(.box) }.frame(height: 100)")))
        XCTAssertFalse(LoomScenePlugin.hostsSeveralScenes(try LoomCompiler.compile("Text(\"no scene\")")))
        XCTAssertTrue(LoomScenePlugin.hostsSeveralScenes(try LoomCompiler.compile(Self.farmAndTool)))
        XCTAssertTrue(LoomScenePlugin.hostsSeveralScenes(try LoomCompiler.compile("VStack { for i in range(3) key i { Scene3D(shadows: false) { Mesh(.box) }.frame(height: 40) } }")))
        let (view, window, single) = try hosted("Scene3D(shadows: false) { Mesh(.box).id(\"only\") }.frame(width: 400, height: 300)")
        defer { window.close() }
        view.updateNow()
        XCTAssertFalse(single.hostsSeveralScenes)
        XCTAssertTrue(single.extras.isEmpty)
    }

    func testTwoScenesInOneViewBothDraw() throws {
        guard Metal3D.shared() != nil else { throw XCTSkip("Metal unavailable") }
        let (view, window, farm) = try hosted(Self.farmAndTool)
        defer { window.close() }
        XCTAssertEqual(farm.extras.count, 1)
        let tool = try XCTUnwrap(farm.extras.first)
        let farmLayer = try XCTUnwrap(farm.renderer?.layer), toolLayer = try XCTUnwrap(tool.renderer?.layer)
        XCTAssertFalse(farmLayer === toolLayer, "each scene has its own drawables")
        XCTAssertNotNil(farmLayer.superlayer)
        XCTAssertNotNil(toolLayer.superlayer)
        XCTAssertFalse(farmLayer.superlayer === toolLayer.superlayer)
        XCTAssertNotNil(farm.scene.node("barn"))
        XCTAssertNil(farm.scene.node("tool"))
        XCTAssertNotNil(tool.scene.node("tool"))
        XCTAssertNil(tool.scene.node("barn"))
        let farmImage = try XCTUnwrap(pixels(farm, CGSize(width: 400, height: 300)))
        let barn = pixel(farmImage, farmImage.width / 2, farmImage.height / 2)
        XCTAssertGreaterThan(barn.x, barn.y + 40, "the farm scene draws its red barn: \(barn)")
        let toolImage = try XCTUnwrap(pixels(tool, CGSize(width: 120, height: 120)))
        let middle = pixel(toolImage, toolImage.width / 2, toolImage.height / 2)
        XCTAssertGreaterThan(middle.y, middle.x + 40, "the tool scene draws its green box: \(middle)")
        XCTAssertEqual(pixel(toolImage, 4, 4).w, 0, "a scene without a background stays transparent over what is behind it")
        XCTAssertEqual(pixel(farmImage, 4, 4).w, 255)
        view.updateNow()
        XCTAssertTrue(farm.extras.first === tool, "a scene keeps its renderer across updates")
    }

    func testAJumpOfTheSizeKeepsTheOldPictureUnscaled() throws {
        guard Metal3D.shared() != nil else { throw XCTSkip("Metal unavailable") }
        let (view, window, plugin) = try hosted("""
        state side = 96
        ZStack { Scene3D(shadows: false) { Mesh(.box) }.frame(width: side, height: side) }.frame(width: 400, height: 300)
        """)
        defer { window.close() }
        let layer = try XCTUnwrap(plugin.renderer?.layer)
        XCTAssertEqual(layer.contentsGravity, .resize)
        for (side, gravity) in [(240, CALayerContentsGravity.center), (260, .resize), (68, .center)] {
            view.runtime.set("side", .int(side))
            view.updateNow()
            XCTAssertEqual(layer.frame.width, CGFloat(side))
            XCTAssertEqual(layer.contentsGravity, gravity)
        }
    }

    func testPickingAndHoverGoToTheSceneUnderThePointer() throws {
        guard Metal3D.shared() != nil else { throw XCTSkip("Metal unavailable") }
        let (view, window, farm) = try hosted(Self.farmAndTool)
        defer { window.close() }
        let tool = try XCTUnwrap(farm.extras.first)
        farm.render(dt: 0)
        tool.render(dt: 0)
        func click(_ point: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
            view.updateNow()
        }
        func move(_ point: CGPoint) {
            let event = NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            view.mouseMoved(with: event)
            view.updateNow()
        }
        let toolCentre = CGPoint(x: 320, y: 220), toolCorner = CGPoint(x: 266, y: 166), barn = CGPoint(x: 200, y: 150)
        click(toolCentre)
        XCTAssertEqual(view.runtime.value(of: "taps")?.asString, "[tool]", "a click on the small scene picks in that scene")
        click(barn)
        XCTAssertEqual(view.runtime.value(of: "taps")?.asString, "[tool][barn]")
        click(toolCorner)
        XCTAssertEqual(view.runtime.value(of: "taps")?.asString, "[tool][barn]", "an empty spot of the top scene never picks the scene behind it")
        move(toolCentre)
        move(barn)
        move(toolCentre)
        XCTAssertEqual(view.runtime.value(of: "seen")?.asString, "[tool][][barn][][tool]", "the scene the pointer leaves clears first, so the last hover is the one under the pointer")
        XCTAssertEqual(farm.query("g3d.position", [.string("tool")]), .list([.double(0), .double(0), .double(0)]), "g3d calls go through the first scene and reach the scene that holds the node")
        XCTAssertEqual(farm.query("g3d.position", [.string("barn")]), .list([.double(0), .double(0), .double(0)]))
        XCTAssertNotNil(farm.query("g3d.time", []).asDouble)
    }

    func testTheExtraSceneComesAndGoesWithItsView() throws {
        guard Metal3D.shared() != nil else { throw XCTSkip("Metal unavailable") }
        let (view, window, farm) = try hosted(Self.farmAndTool)
        defer { window.close() }
        let open = LoomScenePlugin.liveScenes
        XCTAssertTrue(farm.ticking)
        XCTAssertFalse(try XCTUnwrap(farm.extras.first).ticking, "only the first scene runs on tick")
        let toolLayer = try XCTUnwrap(farm.extras.first?.renderer?.layer)
        view.publish("showTool", .bool(false))
        view.updateNow()
        XCTAssertTrue(farm.extras.isEmpty)
        XCTAssertNil(toolLayer.superlayer, "a closed scene gives back its drawables at once")
        XCTAssertEqual(LoomScenePlugin.liveScenes, open - 1)
        XCTAssertNotNil(farm.renderer?.layer.superlayer, "the farm keeps drawing")
        view.publish("showTool", .bool(true))
        view.updateNow()
        XCTAssertEqual(farm.extras.count, 1)
        XCTAssertEqual(LoomScenePlugin.liveScenes, open)
        farm.extras.first?.renderer?.releaseOffscreenMemory()
        XCTAssertEqual(farm.extras.first?.renderer?.releasedOffscreen, true)
        XCTAssertEqual(farm.renderer?.releasedOffscreen, false, "releasing one scene leaves the other alone")
    }

    func testScenesShareModelsAndAtMostFourDraw() throws {
        guard Metal3D.shared() != nil else { throw XCTSkip("Metal unavailable") }
        ModelLibrary.register(name: "shared.glb", payload: ModelPartTests.payload())
        defer { ModelLibrary.unregister(name: "shared.glb") }
        let (view, window, first) = try hosted("""
        VStack(spacing: 0) {
            for i in range(6) key i {
                Scene3D(camera: .ortho(size: 4, position: [0, 0, 5], target: [0, 0, 0]), shadows: false) {
                    Model("shared.glb").id("m\\(i)")
                }.frame(width: 400, height: 50)
            }
        }.frame(width: 400, height: 300)
        """)
        defer { window.close() }
        view.updateNow()
        XCTAssertEqual(first.extras.count, LoomScenePlugin.maxScenes - 1)
        let assets = ([first] + first.extras).compactMap { $0.scene.nodes.first { $0.kind == .model }?.modelAsset }
        XCTAssertEqual(assets.count, LoomScenePlugin.maxScenes)
        XCTAssertTrue(assets.allSatisfy { $0 === assets[0] }, "every scene draws the one cached asset")
        XCTAssertNotNil(first.extras.last?.scene.node("m3"))
    }
}
