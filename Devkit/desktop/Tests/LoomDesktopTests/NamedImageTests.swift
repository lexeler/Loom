#if LOOM_CAPTURE && (os(Linux) || os(Windows))
@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class NamedImageTests: XCTestCase {
    private let size = CGSize(width: 120, height: 48)
    private var wasDrawing = false
    private let named = LoomImageNames.named
    private var asked: [String] = []
    private var album: [String: LoomImage] = [:]

    override func setUp() {
        super.setUp()
        wasDrawing = Desktop.drawsFrames
        DesktopStage.install()
        LoomImageNames.named = { [unowned self] name in
            asked.append(name)
            return album[name]
        }
    }

    override func tearDown() {
        LoomImageNames.named = named
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        Desktop.drawsFrames = wasDrawing
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        LoomView.makeSurface = nil
        super.tearDown()
    }

    private func capture() throws -> (_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 2, { frame($0, $1, $2, $3) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        let picture = try XCTUnwrap(TestPNG.decode(Data(contentsOf: file)))
        return { picture.rgb($0 * 2, $1 * 2) }
    }

    private func vector(_ color: String = "#00ff00", side: Int = 24) throws -> LoomVector {
        try LoomSVG.compile("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(side)\" height=\"\(side)\" viewBox=\"0 0 24 24\"><path d=\"M0 0h24v24H0z\" fill=\"\(color)\"/></svg>").vector
    }

    private func show(_ body: String, theme: LoomTheme = .light) throws -> LoomView {
        let window = LoomViewWindow(size: size)
        try DesktopStage(window, title: "Named").show()
        var context = LoomUIContext(theme: theme, localize: { $0 })
        context.libraries = .standard
        let view = LoomView(document: try LoomCompiler.compile("ZStack(alignment: .topLeading) { \(body) }.fillWidth().fillHeight().background(\"#ffffff\")"), context: context, frame: CGRect(origin: .zero, size: size), trust: .app)
        window.root.addSubview(view)
        return view
    }

    private func images(_ view: LoomView) throws -> Images { try XCTUnwrap(view.surface as? Screen).images }

    func testAPlainNameOfTheAppIsDrawnInTheInkOfItsText() throws {
        album["Icon_Quote"] = LoomImage(vector: try vector())
        let view = try show("HStack(spacing: 0, alignment: .top) { Image(\"Icon_Quote\").color(\"#ff0000\").id(\"mark\") Image(\"Icon_Quote\").renderingMode(\"original\") Image(\"Icon_Quote\").tint(\"#0000ff\") }")
        let shot = try capture()
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "mark"))).size, CGSize(width: 24, height: 24))
        XCTAssertTrue(shot(12, 12) == (255, 0, 0), "\(shot(12, 12))")
        XCTAssertTrue(shot(36, 12) == (0, 255, 0), "\(shot(36, 12))")
        XCTAssertTrue(shot(60, 12) == (0, 0, 255), "\(shot(60, 12))")
        XCTAssertEqual(asked, ["Icon_Quote"])
    }

    func testAPictureOfPixelsKeepsItsSize() throws {
        let pixels = try XCTUnwrap(LoomPixelImage(width: 40, height: 20, bytesPerRow: 160, pixels: (0..<800).flatMap { _ in [0, 0, 255, 255] as [UInt8] }))
        album["Photo"] = LoomImage(pixels, size: CGSize(width: 20, height: 10))
        let view = try show("Image(\"Photo\").renderingMode(\"original\").id(\"photo\")")
        XCTAssertTrue(try capture()(10, 5) == (255, 0, 0))
        XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "photo"))).size, CGSize(width: 20, height: 10))
    }

    func testTheThemeAndItsIconsGoBeforeTheApp() throws {
        for name in ["pictured", "Packed", "Named"] { album[name] = LoomImage(vector: try vector()) }
        var theme = LoomTheme.light
        theme.icons = LoomIconSet(table: try LoomVectorTable(bytes: LoomVectorTable.encode([("Packed", vector("#0000ff", side: 12))])))
        theme.images = { $0 == "pictured" ? LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 255, 255]) : nil }
        let images = try images(show("Spacer()", theme: theme))
        guard case .bitmap? = images.art("pictured") else { return XCTFail("the theme's picture") }
        XCTAssertFalse(images.takesInk("pictured"))
        XCTAssertEqual(images.size("Packed"), CGSize(width: 12, height: 12))
        XCTAssertEqual(images.size("Named"), CGSize(width: 24, height: 24))
        XCTAssertTrue(images.takesInk("Named"))
        XCTAssertEqual(asked, ["Named"])
    }

    func testOnlyPlainNamesAreAskedFor() throws {
        let images = try images(show("Spacer()"))
        for name in ["theme:Icon_Quote", "../Icon_Quote", "a/b", "~x", ".hidden", "two words"] { XCTAssertNil(images.art(name), name) }
        XCTAssertEqual(asked, [])
        XCTAssertNil(images.art("Icon_Unknown"))
        XCTAssertFalse(images.takesInk("Icon_Unknown"))
        XCTAssertFalse(images.holds("Icon_Unknown"))
        XCTAssertEqual(asked, ["Icon_Unknown"])
    }

    func testAWatchedNameWaitsForTheThemeAndALateOneIsAskedForAgain() throws {
        album["Late"] = LoomImage(vector: try vector())
        let view = try show("Image(\"Late\").frame(width: 24, height: 24)")
        LoomImageNames.watch("Late")
        _ = try capture()
        XCTAssertEqual(asked, [])
        LoomImageNames.unwatch("Late")
        XCTAssertNotNil(try images(view).art("Late"))
        album["Late"] = LoomImage(vector: try vector(side: 12))
        LoomImageNames.invalidate(["Late"])
        _ = try capture()
        XCTAssertEqual(try images(view).size("Late"), CGSize(width: 12, height: 12))
        XCTAssertEqual(asked, ["Late", "Late"])
    }
}
#endif
