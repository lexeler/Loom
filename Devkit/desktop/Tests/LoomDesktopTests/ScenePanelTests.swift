#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ScenePanelTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.clock.uptime = { 0 }
        return screen
    }

    private func scene(_ nodes: String, camera: String = ".ortho(size: 4, position: [0, 0, 10], target: [0, 0, 0])") -> String {
        "Scene3D(camera: \(camera), background: \"#000000\") { \(nodes) }.frame(width: 200, height: 200)"
    }

    private func panel(_ views: String, _ look: String = ".material(.unlit)") -> String {
        "Panel3D(.texture, width: 2) { \(views) }.frame(width: 100, height: 100)\(look)"
    }

    private func pixel(_ screen: Screen, _ x: Int, _ y: Int) throws -> [UInt8] {
        let picture = try XCTUnwrap(screen.scenes?.picture(0)), at = (y * picture.width + x) * 4
        return Array(picture.pixels[at..<at + 4])
    }

    private func click(_ screen: Screen, _ point: CGPoint) {
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
    }

    private func drawings(_ screen: Screen) throws -> Int { try XCTUnwrap(screen.scenes?.panels).pictures }

    func testTheViewsOfAPanelAreInTheScene() throws {
        let views = "HStack(spacing: 0) { Rect().fill(\"#ff0000\").frame(width: 50, height: 100); VStack(spacing: 0) { Rect().fill(\"#00ff00\").frame(width: 50, height: 50); Rect().fill(\"#0000ff\").frame(width: 50, height: 50) } }"
        let screen = try open(scene(panel(views)))
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try pixel(screen, 75, 100), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(screen, 125, 75), [0, 255, 0, 255])
        XCTAssertEqual(try pixel(screen, 125, 125), [0, 0, 255, 255])
        XCTAssertEqual(try pixel(screen, 20, 100), [0, 0, 0, 255])
    }

    func testAFadedRoundedAndTurnedViewIsDrawnLikeInTheWindow() throws {
        let views = "ZStack { Rect().fill(\"#ffffff\").frame(width: 100, height: 100); Rect().fill(\"#ff0000\").frame(width: 40, height: 40).rotation(45).opacity(0.5) }"
        let screen = try open(scene(panel(views, ".cornerRadius(50).clip().material(.unlit)")))
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try pixel(screen, 54, 54), [0, 0, 0, 255])
        let middle = try pixel(screen, 100, 100), corner = try pixel(screen, 120, 120)
        XCTAssertEqual(middle[0], 255)
        XCTAssertEqual(Int(middle[1]), 128, accuracy: 1)
        XCTAssertEqual(Int(corner[1]), 255, accuracy: 1)
        XCTAssertEqual(Int(try pixel(screen, 124, 100)[1]), 128, accuracy: 1)
    }

    func testAPanelIsDrawnAgainOnlyWhenItsViewsChange() throws {
        let screen = try open("state on = false\nstate other = 0\nVStack { " + scene(panel("Rect().fill(on ? \"#00ff00\" : \"#ff0000\")") + "; " + panel("Rect().fill(\"#0000ff\")", ".position([5, 0, 0])"))
            + "; Rect().frame(width: other + 1, height: 1) }")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try drawings(screen), 2)
        XCTAssertNil(screen.clock.next)
        screen.frame(size, scale: 1, time: 1)
        screen.runtime.set("other", .int(5))
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(try drawings(screen), 2)
        screen.runtime.set("on", .bool(true))
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(try drawings(screen), 3)
        XCTAssertEqual(try pixel(screen, 100, 90), [0, 255, 0, 255])
        XCTAssertNil(screen.clock.next)
        XCTAssertEqual(screen.scenes?.isRunning, false)
    }

    func testAPanelFollowsAnAnimationInItsViewsToTheEnd() throws {
        let screen = try open("state wide = false\n" + scene(panel("Rect().fill(\"#ff0000\").frame(width: wide ? 100 : 20, height: 100).animation(.linear(0.2))")))
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try pixel(screen, 60, 100)[0], 0)
        screen.runtime.set("wide", .bool(true))
        for step in 0...20 { screen.frame(size, scale: 1, time: 1 + Double(step) / 60) }
        XCTAssertEqual(try pixel(screen, 60, 100)[0], 255)
        let count = try drawings(screen)
        XCTAssertGreaterThan(count, 6)
        for step in 0...5 { screen.frame(size, scale: 1, time: 2 + Double(step) / 60) }
        XCTAssertEqual(try drawings(screen), count)
    }

    private let button = "Rect().fill(\"#ff0000\").frame(width: 40, height: 40).onTap { emit(\"tap\", round(x), round(y)) }"

    func testATapReachesAViewThroughThePerspective() throws {
        let camera = ".perspective(fov: 50, position: [2, 2, 5], target: [0, 0, 0])"
        let screen = try open(scene(panel("\(button)", ".rotation([0, 30, 0])"), camera: camera))
        screen.frame(size, scale: 1, time: 0)
        let scenes = try XCTUnwrap(screen.scenes), element = try XCTUnwrap(screen.runtime.root.children.first)
        let projection = try XCTUnwrap(scenes.panels?.driver?.panelProjection(of: element))
        var taps = 0
        for y in stride(from: 5.0, to: 200, by: 10) {
            for x in stride(from: 5.0, to: 200, by: 10) {
                events = []
                click(screen, CGPoint(x: x, y: y))
                let local = projection.unproject(CGPoint(x: x, y: y)).map { CGPoint(x: $0.x - 30, y: $0.y - 30) }
                let expected = local.flatMap { $0.x >= 0 && $0.y >= 0 && $0.x < 40 && $0.y < 40 ? "tap \(Int($0.x.rounded())) \(Int($0.y.rounded()))" : nil }
                XCTAssertEqual(events, expected.map { [$0] } ?? [], "\(x) \(y)")
                taps += events.count
            }
        }
        XCTAssertGreaterThan(taps, 3)
    }

    func testASlantedViewInAPanelIsDrawnAndTappedInItsPlace() throws {
        let screen = try open(scene(panel(button.replacingOccurrences(of: ".onTap", with: ".transform(matrix: [1, 0, 1, 1, 0, 0]).onTap"))))
        screen.frame(size, scale: 1, time: 0)
        for (x, y, tap) in [(64.0, 82.0, "tap 2 2"), (100, 100, "tap 20 20"), (134, 118, "tap 36 38"), (84, 118, nil), (116, 82, nil)] {
            events = []
            click(screen, CGPoint(x: x, y: y))
            XCTAssertEqual(events, tap.map { [$0] } ?? [], "\(x) \(y)")
            XCTAssertEqual(try pixel(screen, Int(x), Int(y))[0], tap == nil ? 0 : 255, "\(x) \(y)")
        }
    }

    func testTheNearestSolidPanelTakesTheTap() throws {
        func open(_ cover: String) throws -> Screen {
            try self.open(scene(panel(button) + "; " + panel(cover, ".position([0, 0, 1])")))
        }
        for (cover, expected) in [("Rect().fill(\"#ffffff\")", []), ("Rect().fill(.clear)", ["tap 20 20"])] {
            events = []
            let screen = try open(cover)
            screen.frame(size, scale: 1, time: 0)
            click(screen, CGPoint(x: 100, y: 100))
            XCTAssertEqual(events, expected, cover)
        }
    }

    func testOnlyInteractiveViewsOfAPanelKeepATapFromTheScene() throws {
        for (look, expected) in [("", ["tap 20 20", "tap3d"]), (".hoverable(false)", ["tap3d", "tap3d"])] {
            events = []
            let screen = try open("on tap3d(id, x, y, z) { emit(\"tap3d\") }\n" + scene("Mesh(.box).size([4, 4, 0.2]).position([0, 0, -1]); " + panel(button, look)))
            screen.frame(size, scale: 1, time: 0)
            click(screen, CGPoint(x: 100, y: 100))
            click(screen, CGPoint(x: 60, y: 60))
            XCTAssertEqual(events, expected, look)
        }
    }

    func testASliderInAPanelFollowsTheDragThroughTheProjection() throws {
        let screen = try open("state value = 0.0\n" + scene(panel("Slider(value: $value, min: 0, max: 1).frame(width: 100, height: 40)")))
        screen.frame(size, scale: 1, time: 0)
        screen.down(CGPoint(x: 80, y: 100), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 100, y: 100), held: true)
        XCTAssertTrue(screen.awaitsFrame)
        XCTAssertEqual(try XCTUnwrap(screen.runtime.value(of: "value")?.asDouble), 0.5, accuracy: 0.02)
        screen.up(CGPoint(x: 100, y: 100), button: 0, clicks: 1, modifiers: 0)
    }

    func testAMouseMoveOverAPanelAsksForAFrameOnlyWhenItChangesItsViews() throws {
        let views = "VStack(spacing: 0) { Rect().fill(\"#ff0000\").hoverColor(\"#00ff00\").frame(width: 100, height: 50); Rect().fill(\"#0000ff\").frame(width: 100, height: 50) }"
        let screen = try open(scene(panel(views)))
        func asks(_ x: Double, _ y: Double) -> Bool {
            screen.move(CGPoint(x: x, y: y), held: false)
            return screen.awaitsFrame
        }
        screen.frame(size, scale: 1, time: 0)
        _ = asks(100, 125)
        screen.frame(size, scale: 1, time: 1)
        XCTAssertFalse(asks(110, 125))
        XCTAssertFalse(asks(20, 20))
        XCTAssertTrue(asks(100, 75))
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(try pixel(screen, 100, 75), [0, 255, 0, 255])
        XCTAssertFalse(asks(120, 80))
        XCTAssertTrue(asks(120, 125))
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(try pixel(screen, 100, 75), [255, 0, 0, 255])
        XCTAssertFalse(asks(120, 130))
        XCTAssertEqual(try drawings(screen), 3)
    }

    func testAHiddenSceneGivesBackThePicturesAndDrawsThemAgain() throws {
        let screen = try open("state shown = true\nVStack { " + scene(panel("Rect().fill(\"#ff0000\")")) + ".hidden(!shown) }")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertGreaterThan(try XCTUnwrap(screen.scenes).bufferBytes, 200 * 200 * 4 + 100 * 100 * 4)
        screen.runtime.set("shown", .bool(false))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertLessThan(try XCTUnwrap(screen.scenes).bufferBytes, 1000)
        screen.runtime.set("shown", .bool(true))
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(try drawings(screen), 2)
        XCTAssertEqual(try pixel(screen, 100, 100), [255, 0, 0, 255])
    }

    func testAPanelThatTradesPlacesWithAnotherIsDrawnAgain() throws {
        let screen = try open("state first = true\n" + scene(panel("Rect().fill(\"#ff0000\")", ".visible(first).material(.unlit)") + "; " + panel("Rect().fill(\"#00ff00\")", ".visible(!first).material(.unlit)")))
        for (time, first) in [true, false, true].enumerated() {
            screen.runtime.set("first", .bool(first))
            screen.frame(size, scale: 1, time: Double(time))
            XCTAssertEqual(try pixel(screen, 100, 100), first ? [255, 0, 0, 255] : [0, 255, 0, 255])
        }
        XCTAssertEqual(try drawings(screen), 3)
    }

    func testOnlyTheFirstSceneHoldsPanelsAndASceneWithoutThemKeepsNone() throws {
        let views = scene(panel("Rect().fill(\"#ff0000\")")).replacingOccurrences(of: "height: 200)", with: "height: 100)")
        let screen = try open("VStack(spacing: 0) { \(views); \(views) }")
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try drawings(screen), 1)
        let plain = try open(scene("Mesh(.box)"))
        plain.frame(size, scale: 1, time: 0)
        XCTAssertNotNil(plain.scenes)
        XCTAssertNil(plain.scenes?.panels)
    }

    func testBodiesBesideAPanelAreDrawnAsWithoutIt() throws {
        func shot(_ node: String, body: String = ".body(.soft)", links: String = ", links: 6, width: 8") throws -> Data {
            let screen = try open("""
            VStack(spacing: 0) {
                Physics(gravity: [0, 0], paused: true) {
                    VStack { }.frame(width: 60, height: 60).background("#ff0000").offset(x: 20, y: 20)\(body)
                    Circle().fill("#00ff00").frame(width: 20, height: 20).offset(x: 150, y: 70).body(.dynamic).joint(kind: .rope, anchor: [120, 10]\(links))
                }.frame(width: 200, height: 100)
                Scene3D(camera: .ortho(size: 4)) { \(node).visible(false) }.frame(width: 200, height: 100)
            }
            """)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            XCTAssertTrue(try Desktop.run(screen, Options(["panels.loom", "--shot", file.path])))
            XCTAssertEqual(screen.scenes?.panels == nil, node == "Mesh(.box)")
            return try Data(contentsOf: file)
        }
        let beside = panel("Rect()", ""), drawn = try shot(beside)
        XCTAssertEqual(drawn, try shot("Mesh(.box)"))
        XCTAssertNotEqual(drawn, try shot(beside, body: ""))
        XCTAssertNotEqual(drawn, try shot(beside, links: ""))
    }

    func testALayersPanelIsNotDrawnAndTakesNoTap() throws {
        let screen = try open(scene("Panel3D(width: 2) { \(button) }.frame(width: 100, height: 100)"))
        screen.frame(size, scale: 1, time: 0)
        click(screen, CGPoint(x: 100, y: 100))
        XCTAssertEqual(events, [])
        XCTAssertEqual(try pixel(screen, 100, 100), [0, 0, 0, 255])
    }
}
#endif
