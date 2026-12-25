#if LOOM_CAPTURE && LOOM_PORTABLE
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomUI
import XCTest

final class HostPicturesTests: XCTestCase {
    private var pictures: LoomHostPictures!
    private var drew = false

    override func setUp() {
        super.setUp()
        drew = Desktop.drawsFrames
    }

    override func tearDown() {
        pictures = nil
        Desktop.drawsFrames = drew
        super.tearDown()
    }

    private func show(_ source: String, size: CGSize = CGSize(width: 40, height: 20)) throws -> LoomView {
        pictures = try LoomHostPictures(size: size, title: "Pictures")
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: pictures.window.root.bounds, trust: .app)
        view.autoresizingMask = [.width, .height]
        pictures.window.root.addSubview(view)
        return view
    }

    private func pixel(_ image: LoomPixelImage, _ x: Int, _ y: Int) -> [UInt8] { Array(image.pixels[y * image.bytesPerRow + x * 4 ..< y * image.bytesPerRow + x * 4 + 4]) }

    func testAViewHasAPictureWithoutAWindow() throws {
        _ = try show("Rect().fill(\"#0000ff\").fillWidth().fillHeight()")
        let image = try XCTUnwrap(pictures.picture(scale: 2))
        XCTAssertEqual([image.width, image.height], [80, 40])
        XCTAssertEqual(pixel(image, 40, 20), [255, 0, 0, 255])
    }

    func testAPressChangesTheNextPicture() throws {
        _ = try show("state on = false\nRect().fill(on ? \"#00ff00\" : \"#ff0000\").fillWidth().fillHeight().onTap { on = !on }")
        XCTAssertEqual(pixel(try XCTUnwrap(pictures.picture(scale: 1)), 20, 10), [0, 0, 255, 255])
        for kind in [LoomHostPictures.Pointer.move, .down, .up] { pictures.pointer(kind, at: CGPoint(x: 20, y: 10)) }
        XCTAssertEqual(pixel(try XCTUnwrap(pictures.picture(scale: 1)), 20, 10), [0, 255, 0, 255])
    }

    func testAResizedWindowGivesAPictureOfTheNewSize() throws {
        _ = try show("Rect().fill(\"#ff0000\").fillWidth().fillHeight()")
        XCTAssertEqual(try XCTUnwrap(pictures.picture(scale: 1)).width, 40)
        pictures.resize(to: CGSize(width: 60, height: 30))
        let image = try XCTUnwrap(pictures.picture(scale: 1))
        XCTAssertEqual([image.width, image.height], [60, 30])
        XCTAssertEqual(pixel(image, 59, 29), [0, 0, 255, 255])
    }

    func testATextHasInk() throws {
        _ = try show("Text(\"Hello\").fontSize(16).foreground(\"#000000\")", size: CGSize(width: 80, height: 30))
        let image = try XCTUnwrap(pictures.picture(scale: 1))
        let dark = stride(from: 0, to: image.pixels.count, by: 4).filter { image.pixels[$0] < 128 && image.pixels[$0 + 3] > 0 }.count
        XCTAssertGreaterThan(dark, 20)
    }

    func testAnUnknownKeyIsRefused() throws {
        _ = try show("Rect()")
        XCTAssertFalse(pictures.key("nonsense"))
        XCTAssertTrue(pictures.key("escape"))
    }
}
#endif
