#if LOOM_CAPTURE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import XCTest

final class RectMaskTrackTests: XCTestCase {
    func testMaskRectClipsThenHoldsAndDetachesInBothThemes() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/keyframes.mask-rect.loom")
        let size = CGSize(width: 96, height: 96)

        for theme in ["Day", "Night"] {
            func shot(_ steps: [Options.Step], region: [Int]? = nil) throws -> Data {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
                let (draw, ahead) = (Desktop.draw, Desktop.ahead)
                defer {
                    Desktop.draw = draw
                    Desktop.ahead = ahead
                    try? FileManager.default.removeItem(at: file)
                }
                var options = try Options([fixture.path, "--theme", theme, "--size", "96x96", "--scale", "1", "--shot", file.path])
                options.steps = steps
                let state: [String: Value] = region.map {
                    ["reference": .bool(true), "region": .list($0.map { .int($0) })]
                } ?? [:]
                let screen = try Screen(options, state: state)
                Desktop.ahead = 0
                Desktop.draw = { screen.frame(size, scale: $0, time: Desktop.ahead) }
                XCTAssertTrue(try Desktop.run(screen, options))
                return try Data(contentsOf: file)
            }

            let middle = try shot([.wait(0.5)])
            let held = try shot([.wait(5)])
            let removed = try shot([.wait(5), .handle("clearTrack", [])])
            XCTAssertEqual(middle, try shot([], region: [16, 12, 24, 20]), theme)
            XCTAssertEqual(held, try shot([], region: [40, 24, 24, 32]), theme)
            XCTAssertEqual(removed, try shot([], region: [0, 0, 64, 64]), theme)
        }
    }
}
#endif
