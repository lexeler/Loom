#if os(Linux) || os(Windows)
@testable import LoomDesktop
import XCTest

final class ScenePictureTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGNgYGD4//8/AAYBAv4CsjmuAAAAAElFTkSuQmCC")).write(to: folder.appendingPathComponent("two.png"))
        try Data(#"{"two": "two.png", "lost": "lost.png"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func shot(_ view: String) throws -> Data {
        let page = folder.appendingPathComponent("page.loom"), picture = folder.appendingPathComponent("out.png")
        try Data((view + ".frame(width: 64, height: 32)").utf8).write(to: page)
        let options = try Options([page.path, "--media", folder.appendingPathComponent("media.json").path, "--size", "64x32", "--scale", "1", "--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    private func scene(_ maps: String) -> String {
        let nodes = "Light(.ambient, intensity: 1); Mesh(.plane).size([4, 1, 2]).rotation([90, 0, 0]).material(.gloss(\(maps)))"
        return "Scene3D(camera: .ortho(size: 2, position: [0, 0, 10], target: [0, 0, 0]), background: \"#336699\", linear: true) { \(nodes) }"
    }

    func testAPictureOfTheMediaLiesOnAGlossySurface() throws {
        let halves = try shot("HStack(spacing: 0) { Rect().fill(\"#000000\").frame(width: 32, height: 32); Rect().fill(\"#ffffff\").frame(width: 32, height: 32) }")
        let picture = "[\"asset\": \"two\", \"filter\": \"nearest\"]"
        XCTAssertEqual(try shot(scene("\"#ffffff\", texture: \(picture)")), halves)
        XCTAssertEqual(try shot(scene("\"#000000\", emissive: \(picture)")), halves)
        XCTAssertEqual(try shot(scene("\"#ffffff\", texture: \"lost\"")), try shot("Rect().fill(\"#336699\")"))
    }
}
#endif
