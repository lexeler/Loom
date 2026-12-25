#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import CLoomHost
import LoomCore
import LoomNavigation
import LoomUI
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

    private let red = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)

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
}
#endif
