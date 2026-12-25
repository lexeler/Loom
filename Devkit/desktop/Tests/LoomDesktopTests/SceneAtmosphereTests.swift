@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class SceneAtmosphereTests: XCTestCase {
    func testWindWakesCloudShadowsAndPausingStopsTheirFrames() throws {
        prepareDesktopText()
        let source = """
        state gust = 0
        state paused = false
        Scene3D(camera: .ortho(size: 12, position: [0, 10, 0]), shadows: false, paused: paused,
                fields: [.wind(vector: [2, 0, 1])], gust: gust, cloudShadows: true) {
            Mesh(.plane).size([16, 1, 16])
        }.frame(width: 96, height: 96)
        """
        let size = CGSize(width: 96, height: 96)
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        let scenes = try XCTUnwrap(screen.scenes)
        XCTAssertFalse(scenes.isRunning)
        screen.runtime.set("gust", .int(1))
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertTrue(scenes.isRunning)
        screen.runtime.set("paused", .bool(true))
        screen.frame(size, scale: 1, time: 0.2)
        XCTAssertFalse(scenes.isRunning)
    }
}
