@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class ElementShotTests: XCTestCase {
    private let source = """
    state wide = false
    ZStack(alignment: .topLeading) {
        Rect().fill("#ff0000").frame(width: wide ? 60 : 40, height: 20).onTap { wide = true }.id("bar").offset(x: 10, y: 30)
        Rect().fill("#00ff00").frame(width: 50, height: 50).id("cut").offset(x: 80, y: 80)
        Rect().frame(width: 10, height: 10).opacity(0).id("ghost")
    }.frame(width: 100, height: 100)
    """

    private func shot(_ arguments: [String], _ body: String? = nil, size: CGFloat = 100) throws -> Data? {
        let screen = try Screen(document: LoomCompiler.compile(body ?? source), title: "", size: CGSize(width: size, height: size), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        let options = try Options(["element.loom"] + arguments + ["--shot", file.path])
        defer { XCTAssertEqual(FileManager.default.fileExists(atPath: file.path), Desktop.problem == nil) }
        let drawn = try Desktop.run(screen, options)
        XCTAssertTrue(drawn)
        return try? Data(contentsOf: file)
    }

    private func size(_ png: Data?) throws -> [Int] {
        let bytes = [UInt8](try XCTUnwrap(png).dropFirst(16).prefix(8))
        return [bytes[0..<4], bytes[4..<8]].map { $0.reduce(0) { $0 << 8 | Int($1) } }
    }

    func testThePictureHasTheSizeOfTheElement() throws {
        XCTAssertEqual(try size(shot(["--element", "bar", "--scale", "1"])), [40, 20])
        XCTAssertEqual(try size(shot(["--element", "bar", "--scale", "2"])), [80, 40])
        XCTAssertEqual(try size(shot(["--element", "cut", "--scale", "1"])), [20, 20])
        XCTAssertEqual(try size(shot(["--scale", "1"])), [100, 100])
    }

    func testItIsTakenAfterTheLastStep() throws {
        XCTAssertEqual(try size(shot(["--element", "bar", "--scale", "1", "--tap", "bar"])), [60, 20])
    }

    func testAnElementThatCannotBeSeenIsExplained() {
        func problem(_ id: String) -> String {
            do { return try shot(["--element", id]).map { _ in "saved" } ?? "nothing" } catch { return "\(error)" }
        }
        XCTAssertEqual(problem("none"), "cannot save a picture of #none: no element has this id")
        XCTAssertEqual(problem("ghost"), "cannot save a picture of #ghost: it is hidden or fully transparent")
    }

    func testTheOptionNeedsAPicture() {
        XCTAssertThrowsError(try Options(["element.loom", "--element", "bar"])) { XCTAssertEqual("\($0)", "--element needs --shot") }
    }
}
