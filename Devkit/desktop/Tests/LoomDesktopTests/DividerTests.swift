@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import XCTest

final class DividerTests: XCTestCase {
    private func picture(_ view: String, scale: Double) throws -> TestPNG.Picture {
        let source = "ZStack(alignment: .topLeading) { \(view) }.frame(width: 40, height: 40).background(\"#ffffff\")"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 40, height: 40), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["divider.loom", "--scale", "\(scale)", "--shot", file.path])))
        return try XCTUnwrap(TestPNG.decode(try Data(contentsOf: file)))
    }

    private func inked(_ picture: TestPNG.Picture, across: Bool) -> [Int] {
        let middle = (across ? picture.height : picture.width) / 2
        return (0..<(across ? picture.width : picture.height)).filter { (across ? picture.rgb($0, middle) : picture.rgb(middle, $0)).g < 250 }
    }

    private let line = "Divider().foreground(\"#ff0000\")"

    func testALineFillsItsSlotButAThinOneIsOnePixel() throws {
        for scale in [1, 2, 3] {
            let column = try picture("VStack(spacing: 0) { Spacer().frame(height: 10) \(line) }.fillWidth()", scale: Double(scale))
            XCTAssertEqual(inked(column, across: false), Array(10 * scale..<11 * scale), "\(scale)")
            let row = try picture("HStack(spacing: 0) { Spacer().frame(width: 10) \(line) }.fillHeight()", scale: Double(scale))
            XCTAssertEqual(inked(row, across: true), Array(10 * scale..<11 * scale), "\(scale)")
        }
        let lines: [(height: Double, scale: Double, count: Int)] = [(0.5, 2, 1), (0.25, 2, 1), (0.33, 3, 1), (0.5, 1, 1), (0.5, 1.5, 1), (3, 2, 6), (2, 1, 2)]
        for (height, scale, count) in lines {
            let shot = try picture("VStack(spacing: 0) { Spacer().frame(height: 10) \(line).frame(height: \(height)) }.fillWidth()", scale: scale)
            let first = Int(10 * scale)
            XCTAssertEqual(inked(shot, across: false), Array(first..<first + count), "\(height) at \(scale)")
        }
    }

    func testAHairlineInAScrollingRowIsUpright() throws {
        let shot = try picture("ScrollView(.horizontal, spacing: 0) { Spacer().frame(width: 10, height: 40) \(line).frame(width: 0.2, height: 40) }.frame(width: 40, height: 40)", scale: 2)
        XCTAssertEqual(inked(shot, across: true), [20])
        XCTAssertEqual(shot.rgb(20, 40).g, 0)
    }
}
