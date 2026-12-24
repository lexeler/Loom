#if os(Linux) || os(Windows)
@testable import LoomDesktop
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
