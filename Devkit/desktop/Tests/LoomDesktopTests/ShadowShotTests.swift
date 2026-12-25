@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class ShadowShotTests: XCTestCase {
    private func shot(_ corners: String, _ x: Int, _ y: Int) throws -> Data {
        let source = "ZStack(alignment: .topLeading) { Rect().fill(.white).frame(width: 200, height: 200)\(corners).shadow(color: .black, radius: 6, opacity: 0.8).offset(x: \(x), y: \(y)) }.frame(width: 60, height: 60)"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 60, height: 60), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["shadow.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testAShadowFollowsEachCorner() throws {
        for (corner, x, y) in [("topLeading", 20, 20), ("topTrailing", -160, 20), ("bottomLeading", 20, -160), ("bottomTrailing", -160, -160)] {
            let round = try shot(".cornerRadius(\(corner): 24)", x, y)
            XCTAssertEqual(round, try shot(".cornerRadius(24)", x, y), corner)
            XCTAssertNotEqual(round, try shot("", x, y), corner)
        }
        XCTAssertEqual(try shot(".cornerRadius(topTrailing: 24).scaleX(-1)", 20, 20), try shot(".cornerRadius(24).scaleX(-1)", 20, 20))
        XCTAssertEqual(try shot(".cornerRadius(bottomLeading: 24).scaleY(-1)", 20, 20), try shot(".cornerRadius(24).scaleY(-1)", 20, 20))
    }
}
