import Foundation
import XCTest
@testable import LoomDesktop
@testable import LoomRenderer

final class PhotoSizeTests: XCTestCase {
    private var folder = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, color) in ["red", "green", "blue", "orange"].enumerated() {
            let stripes = "HStack(spacing: 0) { for i in range(100) { Rect().fill(i % 2 == 0 ? \"\(color)\" : \"#f0e0d0\").frame(width: 8, height: 600) } }"
            try draw(stripes, size: "800x600").write(to: folder.appendingPathComponent("\(index).png"))
        }
        try Data(#"{"0": "0.png", "1": "1.png", "2": "2.png", "3": "3.png"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func draw(_ source: String, _ steps: [String] = [], size: String = "520x400", scale: Int = 1) throws -> Data {
        let page = folder.appendingPathComponent("page.loom"), out = folder.appendingPathComponent(UUID().uuidString + ".png")
        try Data(source.utf8).write(to: page)
        let media = folder.appendingPathComponent("media.json")
        let options = try Options([page.path, "--size", size, "--scale", "\(scale)", "--shot", out.path] + (FileManager.default.fileExists(atPath: media.path) ? ["--media", media.path] : []) + steps)
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: out)
    }

    private func photo(_ width: String, _ look: String = "") -> String {
        "ZStack { Image(\"0\").frame(width: \(width), height: (\(width)) * 0.75)\(look) }.fillWidth().fillHeight().background(\"#ffffff\")"
    }

    func testAPhotoThatGrowsInLooksLikeOneThatWasThere() throws {
        for scale in [1, 2] {
            let still = try draw(photo("100"), scale: scale)
            for from in ["0.01", "0", "0.37"] {
                let grown = try draw("state shown = false\n" + photo("100", ".scale(shown ? 1 : \(from)).animation(\"linear\", duration: 0.2, value: shown)") + ".onAppear { shown = true }", ["--wait", "1", "--wait", "1"], scale: scale)
                XCTAssertEqual(grown, still, "from \(from) at \(scale)x")
            }
        }
    }

    func testAnEnlargedPhotoIsReadWhole() throws {
        let large = try draw(photo("500")), small = try draw(photo("100"))
        XCTAssertNotEqual(large, small)
        let page = "state large = false\n" + photo("large ? 500 : 100") + ".onTap { large = !large }"
        XCTAssertEqual(try draw(page, ["--click", "260,200", "--wait", "1"]), large)
    }

    func testPhotosLookTheSameAfterScrollingAwayAndBack() throws {
        let page = "ScrollView { List(spacing: 8) { for i in range(40) key i { HStack { Image(\"\\(i % 4)\").contentMode(\"fill\").frame(width: 200, height: 150).cornerRadius(12).clip(); Spacer() } } } }.fillWidth().fillHeight().background(\"#ffffff\")"
        func scrolled(_ times: Int, _ step: Int) -> [String] { (0..<times).flatMap { _ in ["--scroll", "100,200,0,\(step)"] } }
        let settled = ["--wait", "1", "--wait", "1"], near = try draw(page, scrolled(1, -500) + scrolled(1, 500) + settled)
        XCTAssertNotEqual(try draw(page, scrolled(8, -500) + settled), near)
        XCTAssertEqual(try draw(page, scrolled(8, -500) + scrolled(8, 500) + settled), near)
    }

    func testAPhotoIsShownInColorUntilItsGrayPixelsAreThere() throws {
        let images = try Images(icons: nil, media: folder.appendingPathComponent("media.json"))
        guard case let .bitmap(colored, _)? = images.art("0") else { return XCTFail("Expected a photo") }
        guard case let .bitmap(shown, _)? = images.gray("0") else { return XCTFail("Expected the photo in color") }
        XCTAssertEqual(shown, colored)
        let gray = "state gray = false\n" + photo("100", ".grayscale(linear: gray)") + ".onTap { gray = true }"
        XCTAssertNotEqual(try draw(gray, ["--click", "260,200", "--wait", "1"]), try draw(gray, ["--wait", "1"]))
    }
}
