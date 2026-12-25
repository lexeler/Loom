#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class GradientSpaceStageTests: XCTestCase {
    override func setUp() {
        super.setUp()
        DesktopStage.install()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.onNeedsFrame = nil
        super.tearDown()
    }

    private func view(_ lower: String) throws -> LoomView {
        let source = "VStack(spacing: 0) { Rect().fill(\"#00ff00\").frame(width: 40, height: 30); Rect()\(lower).frame(width: 40, height: 70) }"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 40, height: 100), trust: .app)
        view.backgroundToken = "clear"
        return view
    }

    private func shot(_ view: LoomView) throws -> Data {
        let window = LoomViewWindow(size: CGSize(width: 40, height: 100))
        window.root.addSubview(view)
        let stage = try DesktopStage(window, title: "Spaces")
        stage.show()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(stage.screen, Options(["spaces.loom", "--scale", "1", "--shot", file.path])))
        view.removeFromSuperview()
        return try Data(contentsOf: file)
    }

    private func plain(_ first: Int) throws -> Data {
        let colors = (0 ..< 8).map { "\"#" + String(first + $0 * 10, radix: 16) + "00ff\"" }.joined(separator: ", ")
        return try shot(view(".gradient(colors: [\(colors)], angle: 90)"))
    }

    private func ramp(_ y: CGFloat) -> LoomColor {
        LoomColor(red: max(0, min(1, y / 255)), green: 0, blue: 1, alpha: 1)
    }

    func testASpacedElementIsDrawnAsTheGradientOfItsPlaceAndFollowsTheOffset() throws {
        let clear = try shot(view(".fill(\"clear\")")), spaced = try view(".fill(\"#ff0000\").gradient(space: \"card\", samples: 8)")
        XCTAssertEqual(try shot(spaced), clear)
        spaced.setGradientSpace("card", offset: 0) { [unowned self] in self.ramp($0) }
        let near = try plain(30)
        XCTAssertNotEqual(near, clear)
        XCTAssertEqual(try shot(spaced), near)
        spaced.setGradientSpaceOffset("card", 100)
        XCTAssertEqual(try shot(spaced), try plain(130))
        spaced.removeGradientSpace("card")
        XCTAssertEqual(try shot(spaced), clear)
    }
}
#endif
