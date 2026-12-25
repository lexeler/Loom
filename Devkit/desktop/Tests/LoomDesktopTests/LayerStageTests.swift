#if LOOM_PORTABLE
@testable import LoomDesktop
import LoomCompiler
import CLoomHost
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class LayerStageTests: XCTestCase {
    private var window: LoomViewWindow!
    private var stage: DesktopStage!
    private let size = CGSize(width: 400, height: 300)

    override func setUp() {
        super.setUp()
        DesktopStage.install()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.onNeedsFrame = nil
        (window, stage) = (nil, nil)
        super.tearDown()
    }

    private func show(_ view: LoomHostView) throws {
        window = LoomViewWindow(size: size)
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Layers")
        stage.show()
        draw()
    }

    private func draw() {
        for _ in 0..<2 {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Desktop.ahead += 0.5
            frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
        }
    }

    private func shown(_ key: String) -> [LoomRecord] {
        guard case let .list(items)? = stage.screen.runtime.value(of: "views") else { return [] }
        return items.compactMap { item in
            guard case let .record(record) = item, record[key] != .string("") else { return nil }
            return record
        }
    }

    private func hosted(_ layer: SimpleLayer) throws {
        let view = LoomLayerView(layer)
        view.frame = CGRect(x: 100, y: 50, width: layer.bounds.width, height: layer.bounds.height)
        try show(view)
    }

    private let red = LoomColor.loomSRGB(red: 1, green: 0, blue: 0, alpha: 1)

    func testArtworkImageDrawsOneNamedElementOnItsOwn() throws {
        let source = ##"VStack(spacing: 0) { VStack { Rect().fill("#ff0000").frame(width: 20, height: 10).id("hidden") }.opacity(0); Rect().fill("#ff0000").frame(width: 20, height: 10).offset(x: 6, y: 3).id("moved") }"##
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 40), trust: .app)
        try show(view)
        for id in ["hidden", "moved"] {
            let image = try XCTUnwrap(view.artworkImage(source: id, scale: 2))
            XCTAssertEqual([image.width, image.height], [40, 20], id)
            for start in [0, image.pixels.count - 4] {
                XCTAssertEqual(Array(image.pixels[start ..< start + 4]), [0, 0, 255, 255], id)
            }
        }
        XCTAssertNil(view.artworkImage(source: "missing", scale: 2))
        XCTAssertNil(view.artworkImage(source: "hidden", scale: 0))
    }

    func testAGradientAndAShapeAreDrawnAsPictures() throws {
        let parent = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let gradient = LoomEffects.gradientLayer(scale: 1), shape = LoomEffects.shapeLayer(scale: 1)
        gradient.frame = CGRect(x: 0, y: 0, width: 50, height: 20)
        gradient.colors = [red, .white]
        shape.frame = CGRect(x: 10, y: 30, width: 40, height: 40)
        shape.path = LoomEffects.ellipsesPath([CGRect(x: 0, y: 0, width: 40, height: 40)])
        parent.addSublayer(gradient)
        parent.addSublayer(shape)
        try hosted(parent)
        XCTAssertEqual(shown("picture").map { $0["pictureWidth"] }, [.double(50), .double(40)])
        XCTAssertEqual(shown("picture").map { $0["x"] }, [.double(100), .double(110)])
        shape.path = nil
        draw()
        XCTAssertEqual(shown("picture").count, 1)
    }

    func testAMaskedLayerIsDrawnAsOnePictureOfWhatTheMaskLeaves() throws {
        let layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 80, height: 80)), child = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 80, height: 80)), mask = LoomEffects.shapeLayer(scale: 1)
        child.backgroundColor = red
        layer.addSublayer(child)
        mask.path = LoomEffects.ellipsesPath([CGRect(x: 20, y: 30, width: 40, height: 20)])
        layer.mask = mask
        try hosted(layer)
        let drawn = shown("picture")
        XCTAssertEqual(drawn.count, 1)
        XCTAssertEqual(drawn.first?["x"], .double(120))
        XCTAssertEqual(drawn.first?["y"], .double(80))
        XCTAssertEqual(drawn.first?["pictureWidth"], .double(40))
        XCTAssertTrue(shown("fill").isEmpty)
    }

    func testABorderIsDrawnOverTheLayer() throws {
        let layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 60, height: 40))
        layer.backgroundColor = red
        layer.borderWidth = 2
        layer.borderColor = .white
        try hosted(layer)
        XCTAssertEqual(shown("fill").count, 1)
        XCTAssertEqual(shown("picture").map { $0["pictureWidth"] }, [.double(60)])
        layer.borderWidth = 0
        draw()
        XCTAssertTrue(shown("picture").isEmpty)
    }

    func testAMenuPanelIsDrawnWithItsShadowAndItsRim() throws {
        let drew = Desktop.drawsFrames
        defer { Desktop.drawsFrames = drew }
        Desktop.drawsFrames = true
        func colors(rim: Bool, shadow: LoomMenuPanel.Shadow?) throws -> [[UInt8]] {
            let content = LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
            content.backgroundColor = red
            let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: .white, cornerRadius: 12, rim: rim, shadow: shadow)
            panel.frame.origin = CGPoint(x: 60, y: 60)
            try show(panel)
            let image = try XCTUnwrap(stage.screen.picture(of: try XCTUnwrap(stage.screen.runtime.root), scale: 1))
            return [(160, 110), (160, 60), (160, 164), (60, 60), (20, 20)].map { x, y in Array(image.pixels[(y * image.bytesPerRow + x * 4)...].prefix(4)) }
        }
        let clear: [UInt8] = [0, 0, 0, 0], fill: [UInt8] = [0, 0, 255, 255]
        XCTAssertEqual(try colors(rim: false, shadow: nil), [fill, fill, clear, clear, clear])
        let drawn = try colors(rim: true, shadow: .menu)
        XCTAssertEqual([drawn[0], drawn[4]], [fill, clear])
        XCTAssertGreaterThan(drawn[1][0], 90, "the rim lightens the edge")
        XCTAssertGreaterThan(drawn[2][3], 10, "the shadow lies below the panel")
        XCTAssertGreaterThan(drawn[3][3], 0, "the corner shows the shadow")
        XCTAssertEqual(drawn[3][2], 0, "the corner doesn't show the content")
    }

    func testAFlippedLayerPlacesItsSublayersFromTheBottom() throws {
        let layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 60, height: 60)), child = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 60, height: 10))
        child.backgroundColor = red
        layer.addSublayer(child)
        try hosted(layer)
        XCTAssertEqual(shown("fill").last?["y"], .double(50))
        layer.isGeometryFlipped = true
        draw()
        XCTAssertEqual(shown("fill").last?["y"], .double(100))
    }

    func testAPressAndADragMoveAZoomedPicture() throws {
        let content = LoomHostView(frame: .zero), zoom = LoomMagnifyView(content, contentSize: CGSize(width: 100, height: 100))
        var released = 0
        zoom.onRelease = { _ in released += 1 }
        zoom.maxMagnify = 8
        zoom.frame = CGRect(x: 100, y: 50, width: 200, height: 200)
        try show(zoom)
        zoom.add(magnify: 3, for: CGPoint(x: 100, y: 100))
        let before = content.frame.origin
        XCTAssertTrue(stage.takesMouse(1, CGPoint(x: 200, y: 150), button: 0))
        XCTAssertTrue(stage.takesMouse(0, CGPoint(x: 230, y: 140), button: 1))
        XCTAssertTrue(stage.takesMouse(2, CGPoint(x: 230, y: 140), button: 0))
        XCTAssertEqual(content.frame.minX, before.x + 30, accuracy: 1)
        XCTAssertEqual(content.frame.minY, before.y - 10, accuracy: 1)
        XCTAssertEqual(released, 1)
    }

    private func colors(_ points: [(Int, Int)]) throws -> [String] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 1, { width, height, scale, time in frame(width, height, scale, time) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        let picture = try XCTUnwrap(TestPNG.decode(try Data(contentsOf: file)))
        return points.map { x, y in
            let color = picture.rgb(x, y)
            return ["255 255 255": "clear", "255 0 0": "red", "0 255 0": "green", "0 0 255": "blue"]["\(color.r) \(color.g) \(color.b)"] ?? "\(color)"
        }
    }

    private func playing(_ target: LoomHostView, _ frames: LoomKeyframes, _ check: (_ pass: (Double) -> Void) throws -> Void) throws {
        let drew = Desktop.drawsFrames, clock = LoomHostMotion.now
        var now = LoomHostClock.now
        LoomHostMotion.now = { now }
        Desktop.drawsFrames = true
        defer { (Desktop.drawsFrames, LoomHostMotion.now) = (drew, clock) }
        let back = LoomHostView(frame: CGRect(origin: .zero, size: size))
        back.backgroundColor = .white
        back.addSubview(target)
        try show(back)
        target.applyKeyframes(frames, LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
        try check { seconds in
            now += seconds
            draw()
        }
        target.removeKeyframes()
    }

    private func still(_ values: [String: Double], inverted: Bool = false) -> LoomKeyframes {
        var frames = LoomKeyframes(values: values.mapValues { [$0, $0] }, duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear"))
        frames.maskInverted = inverted
        return frames
    }

    private func page() throws -> LoomHostView {
        let page = LoomHostView(frame: CGRect(x: 100, y: 50, width: 200, height: 160))
        page.backgroundColor = red
        page.addSubview(LoomView(document: try LoomCompiler.compile("meta background = \"clear\"\nRect().fill(\"#0000ff\").frame(width: 100, height: 160).id(\"half\")"), context: LoomUIContext(theme: .light, localize: { $0 }),
                                 frame: CGRect(x: 0, y: 0, width: 100, height: 160), trust: .app))
        return page
    }

    private final class Film: LoomLayerProvider {
        let layer = SimpleLayer()
        var nativeContent: LoomHostLayer { layer }
        func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {}
    }

    func testAHostedLayerLiesAtThePlaceOfItsElement() throws {
        let source = """
        state shift = 0
        ZStack(alignment: .topLeading) {
            Rect().fill("#ffffff").frame(width: 400, height: 300)
            ZStack(alignment: .topLeading) {
                Media("film").frame(width: 100, height: 80)
                Rect().fill("#00ff00").frame(width: 20, height: 20).margin(leading: 40, top: 30)
            }.cornerRadius(30).clip().margin(leading: 100 + shift, top: 50)
        }
        """
        let film = Film(), page = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: .zero, size: size), trust: .app)
        film.layer.backgroundColor = LoomColor.loomSRGB(red: 0, green: 0, blue: 1, alpha: 1)
        page.hostedLayers = { $0.kind == .media ? film : nil }
        try show(page)
        XCTAssertEqual(try colors([(125, 65), (150, 90), (102, 52), (198, 128)]), ["blue", "green", "clear", "clear"])
        film.layer.backgroundColor = red
        draw()
        XCTAssertEqual(try colors([(125, 65), (150, 90)]), ["red", "green"])
        page.runtime.set("shift", .int(150))
        page.updateNow()
        draw()
        XCTAssertEqual(try colors([(125, 65), (275, 65), (300, 90)]), ["clear", "red", "green"])
        page.hostedLayers = nil
        draw()
        XCTAssertEqual(try colors([(300, 90)]), ["green"])
    }

    func testAFilmIsCutByTheCornersOfItsPlayer() throws {
        let source = """
        ZStack(alignment: .topLeading) {
            Rect().fill("#ffffff").frame(width: 400, height: 300)
            Media("film").frame(width: 100, height: 80).margin(leading: 100, top: 50)
            Rect().fill("#00ff00").frame(width: 20, height: 20).margin(leading: 140, top: 80)
        }
        """
        let film = Film(), page = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: .zero, size: size), trust: .app)
        let player = SimpleLayer(), picture = SimpleLayer(), bounds = CGRect(x: 0, y: 0, width: 100, height: 80)
        (player.frame, picture.frame) = (bounds, bounds)
        picture.backgroundColor = LoomColor.loomSRGB(red: 0, green: 0, blue: 1, alpha: 1)
        player.addSublayer(picture)
        film.layer.addSublayer(player)
        page.hostedLayers = { $0.kind == .media ? film : nil }
        try show(page)
        let corners = [(102, 52), (197, 52), (102, 127), (197, 127)], inside = [(150, 90), (125, 65)]
        XCTAssertEqual(try colors(corners + inside), ["blue", "blue", "blue", "blue", "green", "blue"])
        let mask = LoomEffects.shapeLayer(scale: 1)
        mask.frame = bounds
        mask.path = LoomImageOptions(topLeft: 30, topRight: 0, bottomLeft: 12, bottomRight: 30).cornerPath(in: bounds)
        player.mask = mask
        draw()
        XCTAssertEqual(try colors(corners + inside), ["clear", "blue", "clear", "clear", "green", "blue"])
        XCTAssertEqual(try colors([(106, 56), (108, 121)]), ["clear", "blue"])
        (player.mask, player.cornerRadius, player.masksToBounds) = (nil, 30, true)
        draw()
        XCTAssertEqual(try colors(corners + inside), ["clear", "clear", "clear", "clear", "green", "blue"])
        player.masksToBounds = false
        draw()
        XCTAssertEqual(try colors(corners), ["blue", "blue", "blue", "blue"])
    }

    func testAMirroredRevealClipsAViewAndItsDocument() throws {
        let frames = LoomKeyframes(values: ["maskWidth": [40, 200], "maskHeight": [40, 160], "maskRadius": [20, 0]], duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear"))
        let points = [(190, 130), (210, 130), (181, 111), (150, 130), (145, 85), (105, 55)]
        let page = try page()
        try playing(page, frames) { pass in
            pass(0)
            XCTAssertEqual(try colors(points), ["blue", "red", "clear", "clear", "clear", "clear"])
            pass(0.5)
            XCTAssertEqual(try colors(points), ["blue", "red", "blue", "blue", "blue", "clear"])
            XCTAssertEqual(try colors([(141, 81), (258, 178)]), ["clear", "clear"], "the corners are round")
            pass(1)
            XCTAssertEqual(try colors(points), ["blue", "red", "blue", "blue", "blue", "blue"])
            page.removeKeyframes()
            pass(0)
            XCTAssertEqual(try colors([(101, 51), (299, 209)]), ["blue", "red"])
            XCTAssertTrue(shown("members").allSatisfy { $0["members"] == nil })
        }
    }

    func testAnInvertedMaskAndAMaskInsideIt() throws {
        var frames = LoomKeyframes(values: ["maskWidth": [0, 80], "maskHeight": [0, 80], "maskRadius": [0, 40]], duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear"))
        frames.maskInverted = true
        let page = try page(), inner = LoomHostView(frame: CGRect(x: 140, y: 0, width: 60, height: 60))
        inner.backgroundColor = LoomColor.loomSRGB(red: 0, green: 1, blue: 0, alpha: 1)
        page.addSubview(inner)
        inner.applyKeyframes(LoomKeyframes(values: ["maskWidth": [20, 20]], duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear")),
                             LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
        let points = [(195, 130), (205, 130), (175, 130), (225, 130), (270, 80), (245, 80), (101, 51)]
        try playing(page, frames) { pass in
            pass(0)
            XCTAssertEqual(try colors(points), ["blue", "red", "blue", "red", "green", "red", "blue"])
            pass(0.5)
            XCTAssertEqual(try colors(points), ["clear", "clear", "blue", "red", "green", "red", "blue"])
            pass(1)
            XCTAssertEqual(try colors(points), ["clear", "clear", "clear", "clear", "green", "red", "blue"])
        }
    }

    func testAMirroredRevealClipsALayer() throws {
        let layer = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 200, height: 160)), child = SimpleLayer(frame: CGRect(x: 0, y: 0, width: 100, height: 160))
        (layer.backgroundColor, child.backgroundColor) = (red, LoomColor.loomSRGB(red: 0, green: 0, blue: 1, alpha: 1))
        layer.addSublayer(child)
        let view = LoomLayerView(layer)
        view.frame = CGRect(x: 100, y: 50, width: 200, height: 160)
        let frames = LoomKeyframes(values: ["maskWidth": [40, 200], "maskHeight": [160, 160], "maskX": [40, 0], "scale": [0.5, 1]], duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear"))
        try playing(view, frames) { pass in
            pass(0)
            XCTAssertEqual(try colors([(205, 130), (215, 130), (225, 130), (235, 130), (195, 130)]), ["clear", "red", "red", "clear", "clear"])
            pass(1)
            XCTAssertEqual(try colors([(101, 51), (299, 209)]), ["blue", "red"])
        }
    }

    func testTheCornersOfAScaledViewAreScaled() throws {
        let page = try page()
        page.cornerRadius = 80
        page.subviews.forEach { $0.removeFromSuperview() }
        try playing(page, still(["scale": 0.5])) { pass in
            pass(0)
            XCTAssertEqual(try colors([(145, 85), (152, 92), (165, 105), (200, 130)]), ["clear", "clear", "red", "red"])
            pass(2)
            XCTAssertEqual(try colors([(110, 60), (115, 65), (130, 80)]), ["clear", "clear", "red"])
        }
    }

    func testAFourthMaskInsideOthersHidesAsARectangle() throws {
        for inverted in [false, true] {
            let views = (0 ..< 4).map { _ in LoomHostView(frame: CGRect(x: 0, y: 0, width: 200, height: 160)) }
            views[0].frame.origin = CGPoint(x: 100, y: 50)
            views.forEach { $0.backgroundColor = red }
            views[3].backgroundColor = LoomColor.loomSRGB(red: 0, green: 1, blue: 0, alpha: 1)
            for (outer, inner) in zip(views, views.dropFirst()) { outer.addSubview(inner) }
            for (view, width) in zip(views.dropFirst(), [120.0, 100, 40]) {
                view.applyKeyframes(still(["maskWidth": width], inverted: inverted && width == 40), LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
            }
            try playing(views[0], still(["maskWidth": 160])) { pass in
                pass(0)
                XCTAssertEqual(try colors([(110, 130), (290, 130), (125, 130), (200, 130)]), ["clear", "clear", "red", inverted ? "red" : "green"])
            }
        }
    }

    func testATurnedViewIsTurnedWithItsMask() throws {
        for (degrees, blue, red) in [(CGFloat(90), (200, 105), (200, 155)), (180, (225, 130), (175, 130)), (-90, (200, 155), (200, 105))] {
            let page = try page()
            page.frameCenterRotation = degrees
            try playing(page, still(["maskWidth": 120, "maskHeight": 20])) { pass in
                pass(0)
                let along = degrees == 180 ? [(145, 130), (255, 130), (200, 115), (200, 145)] : [(200, 75), (200, 185), (185, 130), (215, 130)]
                XCTAssertEqual(try colors([blue, red]), ["blue", "red"], "\(degrees)")
                XCTAssertEqual(try colors(along).map { $0 == "clear" }, [false, false, true, true], "\(degrees)")
            }
        }
        let page = try page()
        page.frameCenterRotation = 90
        try playing(page, still(["maskWidth": 40, "maskHeight": 40, "maskX": 60])) { pass in
            pass(0)
            XCTAssertEqual(try colors([(200, 190), (200, 165), (200, 130), (200, 70)]), ["red", "clear", "clear", "clear"])
        }
    }

    func testAMaskInAMirroredContainerIsMirrored() throws {
        for (turn, inside, outside) in [(CGFloat(0), (260, 130), (140, 130)), (90, (200, 70), (200, 190))] {
            let container = LoomNativeContainerView(frame: CGRect(x: 100, y: 50, width: 200, height: 160)), page = LoomHostView(frame: container.bounds)
            page.backgroundColor = red
            page.frameCenterRotation = turn
            container.addSubview(page)
            container.mirror = CGPoint(x: -1, y: 1)
            page.applyKeyframes(still(["maskWidth": 40, "maskHeight": 40, "maskX": -60]), LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
            try playing(container, still(["opacity": 1])) { pass in
                pass(0)
                XCTAssertEqual(try colors([inside, outside]), ["red", "clear"], "\(turn)")
            }
        }
    }

    func testAPressGoesOnWhileAMaskStartsAndEnds() throws {
        let view = LoomView(document: try LoomCompiler.compile("state taps = 0\nRect().fill(\"#0000ff\").frame(width: 200, height: 200).onTap { taps += 1 }"), context: LoomUIContext(theme: .light, localize: { $0 }),
                            frame: CGRect(x: 0, y: 0, width: 200, height: 200), trust: .app)
        try show(view)
        func press(_ x: Float, _ change: () -> Void) -> Double? {
            mouse(1, x, 100, 0, 1, 0)
            change()
            draw()
            mouse(2, x, 100, 0, 1, 0)
            draw()
            return (view.surface as? Screen)?.runtime.value(of: "taps")?.asDouble
        }
        XCTAssertEqual(press(100) { view.applyKeyframes(still(["maskWidth": 100]), LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil) }, 1)
        XCTAssertEqual(press(10) {}, 2, "a mask doesn't change what a press hits")
        XCTAssertEqual(press(100) { view.removeKeyframes() }, 3)
    }
}
#endif
