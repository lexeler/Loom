@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class GrayImageTests: XCTestCase {
    private func shot(_ view: String) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures/sample.jpg").standardizedFileURL
        try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent("cover.jpg"))
        try Data(#"{"cover": "cover.jpg"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        for (name, color) in [("red", "#ff0000"), ("gray", "#7f7f7f"), ("own", "currentColor")] {
            let icon = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"20\" viewBox=\"0 0 20 20\"><rect x=\"2\" y=\"2\" width=\"16\" height=\"16\" fill=\"\(color)\"/></svg>"
            try Data(icon.utf8).write(to: folder.appendingPathComponent(name + ".svg"))
        }
        try Data("ZStack { \(view) }.fillWidth().fillHeight()".utf8).write(to: folder.appendingPathComponent("gray.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("gray.loom").path, "--media", folder.appendingPathComponent("media.json").path, "--icons", folder.path, "--size", "100x100", "--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    private let cover = "Image(\"cover\").contentMode(.fill).frame(width: 60, height: 60)"

    func testAPictureTurnsGray() throws {
        let gray = try shot(cover + ".grayscale(linear: true)")
        XCTAssertNotEqual(gray, try shot(cover))
        XCTAssertNotEqual(gray, try shot(cover + ".hidden(true)"))
        XCTAssertLessThan(gray.count, try shot(cover).count)
        XCTAssertEqual(try shot(cover + ".grayscale(linear: false)"), try shot(cover))
    }

    func testATintWinsOverGray() throws {
        XCTAssertEqual(try shot(cover + ".tint(.accent).grayscale(linear: true)"), try shot(cover + ".tint(.accent)"))
    }

    func testAnIconUsesTheSameLuminance() throws {
        let size = ".frame(width: 40, height: 40)"
        XCTAssertEqual(LoomLinearGray.rgba(0xff0000ff), 0x828282ff)
        XCTAssertNotEqual(try shot("Image(\"red\")\(size)"), try shot("Image(\"red\")\(size).grayscale(linear: true)"))
        XCTAssertEqual(try shot("Image(\"gray\")\(size)"), try shot("Image(\"gray\")\(size).grayscale(linear: true)"))
        XCTAssertEqual(try shot("Image(\"own\")\(size).color(\"#ff0000\").grayscale(linear: true)"), try shot("Image(\"own\")\(size).color(\"#828282\")"))
        XCTAssertEqual(try shot("Image(\"red\")\(size).grayscale(linear: true)"), try shot("Image(\"own\")\(size).color(\"#828282\")"))
    }
}
