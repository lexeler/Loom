#if LOOM_CAPTURE && (os(Linux) || os(Windows))
@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class HostImageTests: XCTestCase {
    private let size = CGSize(width: 224, height: 48)
    private var wasDrawing = false

    override func setUp() {
        super.setUp()
        wasDrawing = Desktop.drawsFrames
        DesktopStage.install()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        Desktop.drawsFrames = wasDrawing
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        LoomView.makeSurface = nil
        super.tearDown()
    }

    private static var nextFrame: ((Int) -> Bool)?

    private func capture() throws -> TestPNG.Picture {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer {
            Self.nextFrame = nil
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 2, { frame($0, $1, $2, $3) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { HostImageTests.nextFrame?(Int($0)) ?? false }))
        return try XCTUnwrap(TestPNG.decode(Data(contentsOf: file)))
    }

    private func solid(_ color: [UInt8]) throws -> LoomPixelImage {
        let width = 48
        let pixels = (0..<width * 24).flatMap { _ in color }
        return try XCTUnwrap(LoomPixelImage(width: width, height: 24, bytesPerRow: width * 4, pixels: pixels))
    }

    private let document = """
    ZStack(alignment: .topLeading) {
        Image("portrait").id("icon").margin(leading: 8, top: 12)
        Image("portrait").contentMode("center").frame(width: 64, height: 40).margin(leading: 40, top: 4)
        Rect().fill(.accent).frame(width: imageSize("portrait") == nil ? 1 : imageSize("portrait")[0], height: 2).margin(leading: 8, top: 36).id("measure")
    }.fillWidth().fillHeight()
    """

    private func show(_ theme: LoomTheme, _ images: LoomImageSource?, in window: LoomViewWindow, x: CGFloat = 0, source: String? = nil) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source ?? document), theme: theme, frame: CGRect(x: x, y: 0, width: 112, height: 48), images: images, trust: .app)
        window.root.addSubview(view)
        return view
    }

    private func check(_ view: LoomView, width: CGFloat, height: CGFloat, expression: CGFloat, line: UInt = #line) {
        XCTAssertEqual(view.element(id: "icon")?.frame.size, CGSize(width: width, height: height), line: line)
        XCTAssertEqual(view.element(id: "measure")?.frame.width, expression, line: line)
    }

    private func packedIcon() throws -> LoomIconSet {
        let vector = try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\" viewBox=\"0 0 16 16\"><path d=\"M0 0h16v16H0z\"/></svg>").vector
        return LoomIconSet(table: try LoomVectorTable(bytes: LoomVectorTable.encode([("portrait", vector)])))
    }

    func testHostedPicturesKeepTheirOwnSizeAndColorOverAPackedIcon() throws {
        let icons = try packedIcon()
        let red = try solid([20, 30, 220, 255]), green = try solid([20, 180, 30, 255])
        for dark in [false, true] {
            var theme = dark ? LoomTheme.dark : LoomTheme.light
            theme.icons = icons
            theme.imageScale = 2
            let window = LoomViewWindow(size: size)
            try DesktopStage(window, title: "Portraits").show()
            let one = LoomSnapshotImages(), two = LoomSnapshotImages()
            one.set(dark ? green : red, for: "portrait")
            two.set(dark ? red : green, for: "portrait")
            let left = try show(theme, one, in: window)
            let right = try show(theme, two, in: window, x: 112)
            let picture = try capture()
            check(left, width: 24, height: 12, expression: 24)
            check(right, width: 24, height: 12, expression: 24)
            let first = dark ? (30, 180, 20) : (220, 30, 20)
            let second = dark ? (220, 30, 20) : (30, 180, 20)
            XCTAssertTrue(picture.rgb(24, 30) == first)
            XCTAssertTrue(picture.rgb(248, 30) == second)
            XCTAssertTrue(picture.rgb(144, 48) == first)
            XCTAssertTrue(picture.rgb(112, 48) == (dark ? (28, 28, 30) : (255, 255, 255)))
        }
    }

    private final class Pending: LoomImageSource {
        func handles(_ name: String) -> Bool { name == "portrait" }
        func imageSize(_ name: String, scale: CGFloat) -> CGSize? { nil }
        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            LoomImageRequest {}
        }
    }

    func testAPendingNameReturnsToTheThemeOnlyWhenTheSourceLeaves() throws {
        let window = LoomViewWindow(size: size)
        try DesktopStage(window, title: "Pending").show()
        let red = try solid([20, 30, 220, 255])
        var theme = LoomTheme.light
        theme.imageScale = 2
        theme.images = { $0 == "portrait" ? red : nil }
        let view = try show(theme, Pending(), in: window)
        let waiting = try capture()
        check(view, width: 17, height: 17, expression: 1)
        XCTAssertTrue(waiting.rgb(24, 30) == (255, 255, 255))
        view.images = nil
        let restored = try capture()
        check(view, width: 24, height: 12, expression: 24)
        XCTAssertTrue(restored.rgb(24, 30) == (220, 30, 20))
    }

    func testAViewWithoutAnImageScaleFollowsTheWindow() throws {
        let window = LoomViewWindow(size: size)
        try DesktopStage(window, title: "Scale").show()
        let images = LoomSnapshotImages()
        images.set(try solid([20, 30, 220, 255]), for: "portrait")
        let view = try show(.light, images, in: window)
        func draw(_ scale: Float) { frame(Float(size.width), Float(size.height), scale, LoomHostClock.now) }
        draw(1)
        check(view, width: 48, height: 24, expression: 48)
        draw(2)
        check(view, width: 24, height: 12, expression: 24)
        let replacement = try LoomCompiler.compile(document.replacingOccurrences(of: "top: 36", with: "top: 34"))
        view.structuralAnimation = 0.2
        view.update(context: view.context, document: replacement)
        XCTAssertEqual(view.surface.session.structuralAnimation, 0.2)
        draw(2)
        check(view, width: 24, height: 12, expression: 24)
        view.theme.imageScale = 3
        draw(2)
        check(view, width: 16, height: 8, expression: 16)
        view.theme.imageScale = nil
        draw(2)
        check(view, width: 24, height: 12, expression: 24)
    }

    func testAHeldPictureKeepsItsScaleAndColorAfterTheProviderLeaves() throws {
        let window = LoomViewWindow(size: size)
        try DesktopStage(window, title: "Held").show()
        let images = LoomSnapshotImages()
        images.set(try solid([20, 30, 220, 255]), for: "portrait")
        var theme = LoomTheme.light
        theme.icons = try packedIcon()
        let source = #"Image("portrait").holdsFirst().contentMode("center").frame(width: 112, height: 48)"#
        let view = try show(theme, images, in: window, source: source)
        Self.nextFrame = { turn in
            if turn == 0 { view.images = nil }
            return turn == 0
        }
        let held = try capture()
        XCTAssertTrue(held.rgb(112, 48) == (220, 30, 20))
        XCTAssertTrue(held.rgb(72, 48) == (255, 255, 255))
    }

    func testRowsSwitchBetweenPendingAndThemePictures() throws {
        let red = try solid([20, 30, 220, 255])
        var theme = LoomTheme.light
        theme.images = { $0 == "portrait" ? red : nil }
        let source = """
        VStack(spacing: 0) {
            for i in range(2) key i {
                HStack { Image("portrait").contentMode("stretch").frame(width: 112, height: 24) }
            }
        }.fillWidth().fillHeight()
        """
        for adding in [true, false] {
            let window = LoomViewWindow(size: size)
            try DesktopStage(window, title: "Rows").show()
            let view = try show(theme, adding ? nil : Pending(), in: window, source: source)
            Self.nextFrame = { turn in
                if turn == 3 { view.images = adding ? Pending() : nil }
                return turn < 6
            }
            let rows = try capture()
            for y in [24, 72] { XCTAssertTrue(rows.rgb(112, y) == (adding ? (255, 255, 255) : (220, 30, 20))) }
        }
    }
}
#endif
