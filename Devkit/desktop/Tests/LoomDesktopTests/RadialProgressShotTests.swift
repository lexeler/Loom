@testable import LoomDesktop
import LoomCompiler
import XCTest

final class RadialProgressShotTests: XCTestCase {
    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile(body), title: "", size: CGSize(width: 60, height: 60), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        defer { Desktop.ahead = 0 }
        XCTAssertTrue(try Desktop.run(screen, Options(["radial.loom", "--wait", "1", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testTheBackgroundIsADiscWithoutARing() throws {
        XCTAssertEqual(try shot("RadialProgress(\"none\", progress: 0.4).background(.red)"), try shot("Circle().fill(.red).frame(width: 40, height: 40)"))
    }

    func testEveryStateDrawsItsOwnGlyph() throws {
        let states = ["none", "remote", "fetching", "impossible", "play", "success"]
        let shots = try states.map { try shot("RadialProgress(\"\($0)\", progress: 0.4, twist: false).background(.red).color(.black)") }
        XCTAssertEqual(Set(shots).count, states.count)
    }

    func testOnlyALoadingStateShowsTheProgress() throws {
        func drawn(_ state: String, _ progress: Double) throws -> Data {
            try shot("RadialProgress(\"\(state)\", progress: \(progress), twist: false).color(.black)")
        }
        XCTAssertEqual(try drawn("remote", 0.2), try drawn("remote", 0.7))
        XCTAssertNotEqual(try drawn("impossible", 0.2), try drawn("impossible", 0.7))
    }
}
