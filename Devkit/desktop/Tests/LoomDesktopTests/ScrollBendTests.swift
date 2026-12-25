@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomGeometry
import XCTest

final class ScrollBendTests: XCTestCase {
    private let width = 160
    private let height = 100

    private func block(_ color: String, _ points: Int) -> String {
        "Rect().fill(\"\(color)\").frame(width: \(width), height: \(points))"
    }

    private func shot(
        _ modifier: String,
        scroll: String = "ScrollView",
        viewport: Int = 72,
        cover: Range<Int>? = nil,
        shadow: Bool = false,
        empty: Bool = false
    ) throws -> Data {
        let rows = (0 ..< 20).map { block($0.isMultiple(of: 2) ? "red" : "blue", 8) }.joined(separator: " ")
        let content = "VStack(spacing: 0) { \(rows) }" + (shadow ? ".shadow(radius: 3)" : "")
        let view = empty
            ? block("clear", viewport)
            : "\(scroll) { \(content) }.frame(width: \(width), height: \(viewport))\(modifier)"
        return try picture(view, viewport: viewport, cover: cover)
    }

    private func picture(_ view: String, viewport: Int = 72, cover: Range<Int>? = nil) throws -> Data {
        var body = "VStack(spacing: 0) { \(view) \(block("clear", height - viewport)) }"
        if let cover {
            var layers = [String]()
            if cover.lowerBound > 0 { layers.append(block("clear", cover.lowerBound)) }
            layers.append(block("red", cover.count))
            if cover.upperBound < height { layers.append(block("clear", height - cover.upperBound)) }
            body += " VStack(spacing: 0) { \(layers.joined(separator: " ")) }"
        }
        let document = try LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight()")
        let screen = try Screen(document: document, title: "", size: CGSize(width: width, height: height), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["bend.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testOnlyTheBottomBandChanges() throws {
        let flat = try shot("")
        let bent = try shot(".bendsBottom()")
        XCTAssertNotEqual(flat, bent)
        XCTAssertEqual(bent, try shot(".bendsBottom()"))
        let layout = LoomScrollBendLayout(size: CGSize(width: width, height: 72))
        let band = Int(layout.clipFrame.maxY) ..< 72
        XCTAssertEqual(try shot("", cover: band), try shot(".bendsBottom()", cover: band))
        XCTAssertNotEqual(try shot("", cover: band), try shot("", cover: band, empty: true))
    }

    func testDisabledHorizontalAndShortScrollViewsStayFlat() throws {
        XCTAssertEqual(try shot(""), try shot(".bendsBottom(false)"))
        let horizontal = "ScrollView(.horizontal)"
        XCTAssertEqual(try shot("", scroll: horizontal), try shot(".bendsBottom()", scroll: horizontal))
        XCTAssertEqual(try shot("", viewport: 12), try shot(".bendsBottom()", viewport: 12))
    }

    func testNothingEscapesBelowTheViewport() throws {
        let cover = 0 ..< 72
        let background = try shot("", cover: cover, empty: true)
        XCTAssertEqual(try shot(".bendsBottom()", cover: cover), background)
        XCTAssertEqual(try shot(".bendsBottom()", cover: cover, shadow: true), background)
    }

    func testABlurredRowInTheBandKeepsTheEdgeFlat() throws {
        let marked = { try self.picture(self.scroll(self.rows(20, marked: 7, ".blur(2)"), $0)) }
        XCTAssertEqual(try marked(""), try marked(".bendsBottom()"))
        XCTAssertNotEqual(try marked(""), try shot(""))
    }

    func testAShadowBendsWithItsRows() throws {
        XCTAssertNotEqual(try shot("", shadow: true), try shot(".bendsBottom()", shadow: true))
    }

    private func rows(_ count: Int, marked: Int? = nil, _ mark: String = "") -> String {
        let blocks = (0 ..< count).map { block($0.isMultiple(of: 2) ? "red" : "blue", 8) + ($0 == marked ? mark : "") }
        return "VStack(spacing: 0) { \(blocks.joined(separator: " ")) }"
    }

    private func scroll(_ content: String, height: Int = 72, _ modifier: String) -> String {
        "ScrollView { \(content) }.frame(width: \(width), height: \(height))\(modifier)"
    }

    func testABlurredParentKeepsItsBlur() throws {
        let blurred = { try self.picture("VStack(spacing: 0) { \(self.scroll(self.rows(20), $0)) }.blur(4)") }
        XCTAssertEqual(try blurred(""), try blurred(".bendsBottom()"))
        XCTAssertNotEqual(try blurred(""), try shot(""))
    }

    func testARoundedParentCutsTheBentRowsLikeOwnCorners() throws {
        let corners = ".cornerRadius(16).clip()"
        let inside = { try self.picture("VStack(spacing: 0) { \(self.scroll(self.rows(20), $0)) }\(corners)") }
        XCTAssertEqual(try inside(".bendsBottom()"), try shot(corners + ".bendsBottom()"))
        XCTAssertNotEqual(try inside(".bendsBottom()"), try inside(""))
        let twice = { try self.picture("VStack(spacing: 0) { VStack(spacing: 0) { \(self.scroll(self.rows(20), $0)) }\(corners) }.cornerRadius(24).clip()") }
        XCTAssertNotEqual(try twice(".bendsBottom()"), try twice(""))
        XCTAssertNotEqual(try twice(".bendsBottom()"), try inside(".bendsBottom()"))
    }

    func testABendInsideTheBandOfAnotherOneIsKept() throws {
        let nested = { outer, inner in
            let content = "VStack(spacing: 0) { \(self.block("red", 40)) \(self.scroll(self.rows(20), height: 40, inner)) \(self.block("blue", 40)) }"
            return try self.picture(self.scroll(content, outer))
        }
        XCTAssertEqual(try nested(".bendsBottom()", ".bendsBottom()"), try nested("", ".bendsBottom()"))
        XCTAssertNotEqual(try nested("", ".bendsBottom()"), try nested("", ""))
    }

    func testARowBelowTheBandDoesNotTurnTheBendOff() throws {
        let marked = { try self.picture(self.scroll(self.rows(20, marked: 11, ".blur(1)"), $0)) }
        XCTAssertEqual(try marked(""), try shot(""))
        XCTAssertEqual(try marked(".bendsBottom()"), try shot(".bendsBottom()"))
    }
}
