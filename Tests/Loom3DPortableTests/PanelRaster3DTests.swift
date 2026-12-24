@testable import Loom3D
import LoomCompiler
@testable import LoomCore
import LoomSIMD
import XCTest

final class PanelRaster3DTests: XCTestCase {
    private let side = 100
    private var driver = SceneDriver3D(trust: .app)
    private var shown: LoomRuntime?

    private func stage(_ nodes: String, _ arguments: String = "", camera: String = "position: [0, 0, 10], target: [0, 0, 0]", look: String = "") throws -> LoomRuntime {
        LoomRuntime(document: try LoomCompiler.compile("""
        state shown = true
        state x = 0.0
        Scene3D(camera: .ortho(size: 4, \(camera)), background: "#000000"\(arguments)) {
            \(nodes)
        }\(look).frame(width: 100, height: 100)
        """), trust: .app)
    }

    private func panel(_ look: String = "", _ arguments: String = "width: 2") -> String {
        "Panel3D(.texture, \(arguments)) { Rect() }.frame(width: 100, height: 100)\(look)"
    }

    private func scene(_ runtime: LoomRuntime) throws -> Element {
        var found = runtime.root.kind == .scene3D ? runtime.root : nil
        runtime.root.forEachDescendant { if $0.kind == .scene3D { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func draw(_ runtime: LoomRuntime, _ texels: [SIMD4<UInt8>] = [SIMD4(255, 0, 0, 255)], width: Int = 1, sprite: SceneSprite3D? = nil) throws -> Bool {
        shown = runtime
        _ = runtime.flush()
        let scene = try scene(runtime)
        scene.frame = CGRect(x: 0, y: 0, width: side, height: side)
        scene.forEachDescendant { if $0.style.panel3d != .null { $0.frame = CGRect(x: 0, y: 0, width: 100, height: 100) } }
        driver.holdsPanels = true
        driver.sync(scene)
        let height = texels.count / width
        for view in driver.panelViews(backing: 1) {
            driver.show(PanelPicture3D(width: width, height: height, extent: CGSize(width: width, height: height), texels: texels), for: view.element)
        }
        return driver.draw(width: side, height: side) { _ in sprite }
    }

    private func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(driver.pixels[(y * side + x) * 4..<(y * side + x) * 4 + 4]) }

    func testAPanelIsDrawnAtItsWidthAndTheRightWayUp() throws {
        let colors = [SIMD4<UInt8>(255, 0, 0, 255), SIMD4(0, 255, 0, 255), SIMD4(0, 0, 255, 255), SIMD4(255, 255, 255, 255)]
        XCTAssertTrue(try draw(try stage(panel(".material(.unlit)")), colors, width: 2))
        XCTAssertEqual([pixel(28, 28), pixel(71, 28), pixel(28, 71), pixel(71, 71)], colors.map { [$0.x, $0.y, $0.z, $0.w] })
        XCTAssertEqual([pixel(24, 50), pixel(75, 50), pixel(50, 24), pixel(50, 75)], Array(repeating: [0, 0, 0, 255], count: 4))
    }

    func testAMeshHidesAPanelAndAPanelHidesAMesh() throws {
        let box = "Mesh(.box).size([1, 1, 0.2]).material(.unlit(\"#00ff00\"))"
        XCTAssertTrue(try draw(try stage(box + ".position([-0.5, 0, 1]); " + box + ".position([0.5, 0, -1]); " + panel(".material(.unlit)"))))
        XCTAssertEqual([pixel(40, 50), pixel(60, 50)], [[0, 255, 0, 255], [255, 0, 0, 255]])
    }

    func testAClearPartShowsWhatIsBehindAndAThinOneMixesWithIt() throws {
        let box = "Mesh(.box).size([4, 4, 0.2]).position([0, 0, -1]).material(.unlit(\"#0000ff\"))"
        XCTAssertTrue(try draw(try stage(box + "; " + panel(".material(.unlit)")), [SIMD4(0, 0, 0, 0), SIMD4(128, 0, 0, 128)], width: 2))
        XCTAssertEqual([pixel(28, 50), pixel(71, 50)], [[0, 0, 255, 255], [128, 0, 127, 255]])
    }

    func testSpritesAreDrawnAfterThePanelsAndHideBehindThem() throws {
        let sprite = try XCTUnwrap(SceneSprite3D(width: 1, height: 1, bgra: [0, 128, 0, 128]))
        func spark(_ x: Double, _ z: Double) -> String {
            "Emitter3D(image: \"spark\", rate: 2, life: 3, velocity: 0, size: 0.4, warmUp: 0.6).position([\(x), 0, \(z)])"
        }
        XCTAssertTrue(try draw(try stage([spark(-0.5, 1), spark(0.5, -1), spark(1.5, -1), panel(".material(.unlit)")].joined(separator: "; ")), sprite: sprite))
        XCTAssertEqual([pixel(37, 50), pixel(62, 50), pixel(87, 50)], [[127, 128, 0, 255], [255, 0, 0, 255], [0, 128, 0, 255]])
    }

    func testPlacedInstancesAreDrawnBehindAndInFrontOfAPanel() throws {
        let document = try LoomCompiler.compile(#"""
        shader paint """
        LOOM_INSTANCE(paint) { return half4(half3(instance.args.rgb), 1.0h); }
        """
        shader paintPlace """
        LOOM_PLACE(paintPlace) {
            return float4x4(float4(u.size * u.args[0].xy, u.size.y * u.args[0].z, 0.0), u.args[1], float4(0.0), float4(1.0, 0.0, 0.0, 0.0));
        }
        """
        Scene3D(camera: .ortho(size: 4, position: [0, 0, 10], target: [0, 0, 0]), background: "clear") {
            Panel3D(.texture, width: 2) { Rect() }.frame(width: 100, height: 100).material(.unlit)
            Sprites3D("paint", [0.5, 0.5, 0.8, 0], [0, 0, 1, 1], instances: 1, place: "paintPlace", depth: .back)
            Sprites3D("paint", [0.5, 0.5, 0.1, 0], [0, 1, 0, 1], instances: 1, place: "paintPlace", depth: .front)
        }.frame(width: 100, height: 100)
        """#, trust: .app)
        driver = SceneDriver3D(trust: .app, materials: SceneDriver3D.materials(in: document))
        XCTAssertTrue(try draw(LoomRuntime(document: document, trust: .app), [SIMD4(255, 0, 0, 255), SIMD4(128, 0, 0, 128)], width: 2))
        XCTAssertEqual([pixel(15, 50), pixel(30, 50), pixel(70, 50), pixel(50, 50)],
                       [[0, 0, 255, 255], [255, 0, 0, 255], [128, 0, 127, 255], [0, 255, 0, 255]])
    }

    func testGrassShowsThroughAThinPanel() throws {
        let grass = "GlyphGrass(area: [1, 1], density: 1, height: 1, patches: 0, sway: 0, colors: [\"#00ff00\"]).position([0.5, -0.5, 0.5])"
        driver.glyphMask = { _, width, height, _ in Array(repeating: 255, count: width * height) }
        XCTAssertTrue(try draw(try stage("Light(.ambient, intensity: 1); " + panel(".position([0, 0, 2]).material(.unlit)") + "; " + grass), [SIMD4(128, 0, 0, 128)]))
        XCTAssertEqual(pixel(28, 50), [128, 0, 0, 255])
        XCTAssertEqual(pixel(50, 50)[0], 128)
        XCTAssertGreaterThan(pixel(50, 50)[1], 60)
    }

    func testAPanelShowsThroughTheGapsOfAGlyphMeshAndMixesWithItsStrokes() throws {
        let glyphs = "Mesh(.box).size([2, 2, 0.1]).position([0, 0, 1]).material(.glyphs(\"#ff0000\", alphabet: \"B\", scale: 8, cutout: 0.5, grain: 0, ink: 1)); "
        func draw(_ z: Int, _ texel: SIMD4<UInt8>) throws -> [[UInt8]] {
            driver = SceneDriver3D(trust: .app)
            driver.glyphProvider = { _, width, height, _ in (0..<(width * height)).map { $0 % width < width / 2 ? 255 : 0 } }
            XCTAssertTrue(try self.draw(try stage("Light(.ambient, intensity: 1.25); " + glyphs + panel(".position([0, 0, \(z)]).material(.unlit)")), [texel]))
            return [pixel(54, 55), pixel(66, 55)]
        }
        XCTAssertEqual(try draw(0, SIMD4(0, 0, 255, 255)), [[255, 0, 0, 255], [0, 0, 255, 255]])
        XCTAssertEqual(try draw(2, SIMD4(0, 0, 128, 128)), [[127, 0, 128, 255], [0, 0, 128, 255]])
    }

    func testAPanelWithoutADepthIsDrawnWithoutItsLight() throws {
        XCTAssertTrue(try draw(try stage("Light(.directional, intensity: 1, direction: [0, 0, -1]); " + panel(".scale([1, 1, 0])"))))
        XCTAssertEqual(pixel(50, 50), [0, 0, 0, 255])
    }

    func testAPanelIsPartOfTheAsciiPictureWithItsOwnLook() throws {
        let nodes = ["Mesh(.box).size([4, 4, 0.2]).position([0, 0, -1]).material(.unlit(\"#0000ff\"))",
                     "Mesh(.box).size([1, 1, 0.2]).position([-0.5, 0, 1]).material(.unlit(\"#00ff00\"))",
                     panel(".material(.unlit).ascii(.glow, fill: 0.5)")].joined(separator: "; ")
        let texels = [SIMD4<UInt8>(255, 0, 0, 255), SIMD4(128, 0, 0, 128)]
        XCTAssertTrue(try draw(try stage(nodes), texels, width: 2))
        var view = driver.view
        view.ascii = true
        let raster = SceneRaster3D(), quads = try XCTUnwrap(driver.panels).quads(driver.scene)
        XCTAssertTrue(raster.draw(driver.scene, view, width: side, height: side, panels: quads))
        let places = [(10, 50), (28, 50), (28, 30), (71, 50)].map { $1 * side + $0 }
        XCTAssertEqual(places.map { Array(raster.pixels[$0 * 4..<$0 * 4 + 4]) }, [[0, 0, 255, 255], [0, 255, 0, 255], [255, 0, 0, 255], [128, 0, 127, 255]])
        XCTAssertEqual(places.map { [raster.asciiInfo[$0].y, raster.asciiInfo[$0].z] }, [[0, 0], [0, 0], [3, 1], [3, 1]])
        XCTAssertEqual(raster.asciiSets[1], F4(1, 0.5, 0, 1))
        let depths = places.map { raster.asciiDepth[$0] }
        XCTAssertLessThan(depths[1], depths[2])
        XCTAssertLessThan(depths[2], depths[0])
        XCTAssertEqual(depths[2], depths[3], accuracy: 1e-5)

        let whole = try stage(panel(".material(.unlit)"), look: ".ascii(true, cell: [10, 10], ramp: \"#\", edges: false, crisp: true)")
        driver = SceneDriver3D(trust: .app)
        driver.glyphMask = { _, width, height, _ in Array(repeating: 255, count: width * height) }
        XCTAssertTrue(try draw(whole))
        XCTAssertGreaterThan(Int(pixel(50, 50)[0]), Int(pixel(10, 50)[0]) + 60)
        XCTAssertFalse(driver.draw(width: side, height: side))
    }

    func testAnEdgeOverAnEdgeKeepsBothColors() throws {
        let front = "Mesh(.box).size([1.02, 4, 0.2]).position([-1.5, 0, 2]).material(.unlit(\"#00ff00\"))"
        XCTAssertTrue(try draw(try stage(front + "; " + panel(".material(.unlit)"))))
        let edge = pixel(25, 50)
        XCTAssertEqual(edge[2], 0)
        XCTAssertGreaterThan(edge[1], 0)
        XCTAssertGreaterThan(edge[0], 0)
        XCTAssertEqual(Int(edge[0]) + Int(edge[1]), 255, accuracy: 2)
    }

    func testLightFogShadeAndMaterialReachAPanel() throws {
        let light = "Light(.ambient, intensity: 0.5); "
        func red(_ nodes: String, _ arguments: String = "") throws -> UInt8 {
            driver = SceneDriver3D(trust: .app)
            XCTAssertTrue(try draw(try stage(nodes, arguments)))
            return pixel(50, 50)[0]
        }
        XCTAssertEqual(try red(light + panel()), 102)
        XCTAssertEqual(try red(light + panel(".material(.unlit)")), 255)
        XCTAssertEqual(try red(light + panel("", "width: 2, shade: 0")), 255)
        XCTAssertEqual(try red(light + panel("", "width: 2, shade: 0.5")), 179)
        XCTAssertEqual(try red(light + panel(".material(.unlit)"), ", fog: [5, 15]"), 127)
    }

    func testAPanelCastsAndReceivesShadows() throws {
        let light = "Light(.ambient, intensity: 0.2); Light(.directional, intensity: 0.8, direction: [1, -1, 0]); ", above = "position: [0, 8, 0], target: [0, 0, 0]"
        func shades(_ nodes: String, ink: UInt8 = 255) throws -> (lit: Int, shaded: Int) {
            driver = SceneDriver3D(trust: .app)
            driver.glyphProvider = { _, width, height, _ in Array(repeating: ink, count: width * height) }
            XCTAssertTrue(try draw(try stage(light + nodes, camera: above), [SIMD4(255, 255, 255, 255)]))
            return (Int(pixel(25, 50)[0]), Int(pixel(75, 50)[0]))
        }
        let plane = "Mesh(.plane).size([4, 1, 4]).castShadow(false)", flat = ".rotation([-90, 0, 0])"
        let cast = try shades(plane + "; " + panel(flat + ".position([0, 1, 0])", "width: 1"))
        XCTAssertGreaterThan(cast.lit - cast.shaded, 60)
        let still = try shades(plane + "; " + panel(flat + ".position([0, 1, 0]).castShadow(false)", "width: 1"))
        XCTAssertEqual(still.lit, still.shaded)
        let box = "; Mesh(.box).size([0.8, 1, 0.8]).position([0, 1, 0])"
        let taken = try shades(panel(flat, "width: 4") + box)
        XCTAssertGreaterThan(taken.lit - taken.shaded, 60)
        let refused = try shades(panel(flat + ".receiveShadow(false)", "width: 4") + box)
        XCTAssertEqual(refused.lit, refused.shaded)
        let letters = box + ".material(.glyphs(\"#ffffff\", alphabet: \"B\", cutout: 0.5))"
        for (ink, isShaded) in [(UInt8(255), true), (0, false)] {
            let written = try shades(panel(flat, "width: 4") + letters, ink: ink)
            XCTAssertEqual(written.lit - written.shaded > 60, isShaded)
        }
    }

    func testMovingCloudsShadeALitPanelAndKeepItDrawing() throws {
        let light = "Light(.ambient, intensity: 0.2); Light(.directional, intensity: 0.8, direction: [0, -1, 0]); "
        func shades(_ look: String) throws -> Set<UInt8> {
            driver = SceneDriver3D(trust: .app)
            XCTAssertTrue(try draw(try stage(light + panel(".rotation([-90, 0, 0])" + look, "width: 4"), #", cloudShadows: ["scale": 3, "darkness": 1]"#, camera: "position: [0, 8, 0], target: [0, 0, 0]")))
            return Set((0..<side).map { pixel($0, 50)[0] })
        }
        XCTAssertGreaterThan(try shades("").count, 5)
        XCTAssertTrue(driver.wantsClock)
        XCTAssertEqual(try shades(".material(.unlit)"), [255])
        XCTAssertFalse(driver.wantsClock)
    }

    func testSixBevelledPanelsCloseACube() throws {
        let turns = ["[0, 0, 0]", "[0, 90, 0]", "[0, 180, 0]", "[0, -90, 0]", "[-90, 0, 0]", "[90, 0, 0]"]
        let places = ["[0, 0, 1]", "[1, 0, 0]", "[0, 0, -1]", "[-1, 0, 0]", "[0, 1, 0]", "[0, -1, 0]"]
        let faces = zip(turns, places).map { panel(".position(\($1)).rotation(\($0))", "width: 2, bevel: 0.3") }.joined(separator: "; ")
        XCTAssertTrue(try draw(try stage("Light(.ambient, intensity: 0.4); Light(.directional, intensity: 0.6, direction: [0, 0, -1]); Group { \(faces) }.rotation([25, 35, 0])")))
        var spans = 0
        for y in 0..<side {
            let covered = (0..<side).filter { pixel($0, y)[0] > 0 }
            guard let first = covered.first, let last = covered.last else { continue }
            spans += 1
            XCTAssertEqual(covered.count, last - first + 1, "row \(y)")
        }
        XCTAssertGreaterThan(spans, 60)
    }

    func testABevelRoundsTheCornersAndBendsTheLight() throws {
        let light = "Light(.ambient, intensity: 0.2); Light(.directional, intensity: 0.8, direction: [0, 0, -1]); "
        XCTAssertTrue(try draw(try stage(light + panel("", "width: 2, bevel: 0.5"))))
        XCTAssertEqual(pixel(26, 26)[0], 0)
        XCTAssertGreaterThan(pixel(50, 26)[0], 0)
        XCTAssertLessThan(pixel(50, 27)[0], pixel(50, 50)[0])
    }

    func testAPanelAtRestIsNotDrawnAgainAndLeavesWithItsPicture() throws {
        let runtime = try stage("if shown { \(panel(".position([x, 0, 0])")) }")
        XCTAssertTrue(try draw(runtime))
        driver.sync(try scene(runtime))
        XCTAssertFalse(driver.wantsClock)
        XCTAssertFalse(driver.draw(width: side, height: side))
        let bytes = driver.bufferBytes
        runtime.set("shown", .bool(false))
        XCTAssertTrue(try draw(runtime))
        XCTAssertEqual(pixel(50, 50), [0, 0, 0, 255])
        XCTAssertLessThan(driver.bufferBytes, bytes)
    }

    func testHitsAreInThePanelNearestFirstAndStopAtAMesh() throws {
        let near = panel(".position([0.5, 0, 1]).id(\"near\")"), far = panel(".id(\"far\")")
        let runtime = try stage(near + "; " + far)
        XCTAssertTrue(try draw(runtime))
        let both = driver.panelHits(at: CGPoint(x: 60, y: 40))
        XCTAssertEqual(both.map { $0.element.style.id }, ["near", "far"])
        XCTAssertEqual(try XCTUnwrap(both.last).point.x, 70, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(both.last).point.y, 30, accuracy: 0.01)
        XCTAssertEqual(driver.panelHits(at: CGPoint(x: 30, y: 40)).map { $0.element.style.id }, ["far"])
        XCTAssertTrue(driver.panelHits(at: CGPoint(x: 10, y: 40)).isEmpty)
        let covered = try stage(far + "; Mesh(.box).size(0.2).position([0, 0, 1])")
        XCTAssertTrue(try draw(covered))
        XCTAssertTrue(driver.panelHits(at: CGPoint(x: 60, y: 40)).isEmpty)
    }

    func testAPointGoesThroughThePerspectiveAndBack() throws {
        var world = M3D.trs(F3(0.4, 0.2, -1), F3(20, 40, 10), F3(repeating: 1))
        world.columns.3.w = 1
        let camera = M3D.perspective(fovY: 0.9, aspect: 2, near: 0.1, far: 50) * M3D.lookAt(eye: F3(0, 1, 5), target: .zero)
        let frame = CGRect(x: 10, y: 20, width: 200, height: 100)
        let projection = PanelProjection3D(PanelPlacement.panelMatrix(size: CGSize(width: 400, height: 200), panelWidth: 3, frame: frame, viewProj: camera, world: world), frame: frame)
        for point in [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 37, y: 81), CGPoint(x: 200, y: 100)] {
            let placed = try XCTUnwrap(projection.project(point)).point, back = try XCTUnwrap(projection.unproject(placed)), tangent = try XCTUnwrap(projection.tangent(at: point))
            XCTAssertEqual(back.x, point.x, accuracy: 1e-6)
            XCTAssertEqual(back.y, point.y, accuracy: 1e-6)
            XCTAssertEqual(tangent.a * Double(point.x) + tangent.c * Double(point.y) + tangent.tx, Double(placed.x), accuracy: 1e-6)
            let near = try XCTUnwrap(projection.project(CGPoint(x: point.x + 0.001, y: point.y))).point
            XCTAssertEqual(tangent.a, Double(near.x - placed.x) / 0.001, accuracy: 1e-3)
        }
    }

    func testAPictureKeepsToTheMemoryOfItsTrust() throws {
        let sizes = [CGSize(width: 2000, height: 2000), CGSize(width: 1000, height: 1000)]
        for (trust, megabytes) in [(LoomTrust.untrusted, 8), (.user, 32), (.app, 64)] {
            var budget = PanelBudget3D(trust, backing: 2, sizes: sizes)
            let bytes = try sizes.reduce(0) { total, size in
                let (width, height) = try XCTUnwrap(budget.take(size))
                return total + width * height * 8
            }
            XCTAssertEqual(bytes, megabytes << 20, accuracy: 6000 * 8)
        }
        XCTAssertEqual(PanelBudget3D(.untrusted, backing: 2, sizes: [CGSize(width: 100, height: 100)]).scale, 2)
        XCTAssertEqual([CGFloat.nan, 0, 100].map { PanelBudget3D(.app, backing: $0, sizes: []).scale }, [1, 0.25, 8])
        var long = PanelBudget3D(.app, backing: 1, sizes: [CGSize(width: 20_000, height: 1)])
        XCTAssertNil(long.take(CGSize(width: 20_000, height: 1)))
    }

    func testPanelsPastTheMemoryLimitKeepNoPicture() {
        let sizes = Array(repeating: CGSize(width: 2000, height: 2000), count: 10)
        var budget = PanelBudget3D(.untrusted, backing: 2, sizes: sizes)
        XCTAssertEqual(budget.scale, 0.25)
        XCTAssertEqual(sizes.map { budget.take($0) != nil }, Array(repeating: true, count: 4) + Array(repeating: false, count: 6))
        XCTAssertNotNil(budget.take(CGSize(width: 100, height: 100)))
    }
}
