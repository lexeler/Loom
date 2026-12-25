@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class ChartAccessTests: XCTestCase {
    private let size = CGSize(width: 400, height: 380)

    private func open(type: String = "line", chart: String = "") throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("""
        state days = [1704067200.0, 1704153600.0, 1704240000.0, 1704326400.0]
        state series = [
            ["id": "y0", "name": "Joined", "color": "#34C759", "values": [10.0, 50.0, 20.0, 30.0]],
            ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [20.0, 40.0, 10.0, 30.0]]
        ]
        state range = [0.2, 0.8]
        state visible = []
        VStack(spacing: 0) {
            Chart(type: .\(type), series: series, x: days, range: $range, visible: $visible\(chart)).fillWidth().frame(height: 250)
            ChartPreview(type: .\(type), series: series, x: days, range: $range, visible: $visible).fillWidth().frame(height: 48)
            ChartLegend(series: series, visible: $visible).fillWidth()
        }
        """), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func node(_ screen: Screen, _ label: String) throws -> Access.Node {
        try XCTUnwrap(screen.accessNodes().first { $0.label == label })
    }

    private func perform(_ screen: Screen, _ label: String, _ name: String) throws {
        let node = try node(screen, label), index = try XCTUnwrap(node.names.firstIndex(of: name))
        screen.perform(node, .named, value: Double(index), text: "")
        screen.frame(size, scale: 1, time: 0)
    }

    func testAChartItsPreviewAndItsLegendAreRead() throws {
        let nodes = try open(chart: ", title: \"Members\"").accessNodes()
        XCTAssertEqual(nodes.map(\.label), ["Members", "Chart range", "Chart series"])
        XCTAssertEqual(nodes.map(\.role), [.image, .slider, .group])
        XCTAssertEqual(nodes.map(\.value), ["line, 2 series", "20%–80%", "Joined, Left"])
        XCTAssertEqual(nodes.map(\.names), [[], ["Shorter Period", "Longer Period", "Reset Range"], ["Joined", "Left"]])
        XCTAssertTrue(nodes.allSatisfy { !$0.allowed.contains(.press) })
    }

    func testPeriodActionsMoveTheChartAndItsBinding() throws {
        let screen = try open()
        try perform(screen, "Chart range", "Shorter Period")
        XCTAssertEqual(try node(screen, "Chart range").value, "29%–71%")
        XCTAssertEqual(screen.runtime.value(of: "range")?.asList?.first?.asDouble ?? 0, 0.29, accuracy: 1e-9)
        try perform(screen, "Chart range", "Longer Period")
        XCTAssertEqual(try node(screen, "Chart range").value, "20%–80%")
        try perform(screen, "Chart range", "Reset Range")
        XCTAssertEqual(try node(screen, "Chart range").value, "0%–100%")
    }

    func testLegendActionsHideASeriesButNeverTheLastOne() throws {
        let screen = try open()
        try perform(screen, "Chart series", "Joined")
        XCTAssertEqual(try node(screen, "Chart series").value, "Left")
        try perform(screen, "Chart series", "Left")
        XCTAssertEqual(try node(screen, "Chart series").value, "Left")
        try perform(screen, "Chart series", "Joined")
        XCTAssertEqual(try node(screen, "Chart series").value, "Joined, Left")
    }

    func testAPieZoomIsPagedDayByDay() throws {
        let screen = try open(type: "percent", chart: ", zoomToPie: true")
        screen.down(CGPoint(x: 200, y: 100), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 200, y: 100), button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
        XCTAssertEqual(try node(screen, "Chart").value, "pie, 2 series")
        let zoomed = try node(screen, "Chart range")
        XCTAssertEqual(zoomed.names, ["Previous", "Next"])
        try perform(screen, "Chart range", "Next")
        XCTAssertNotEqual(try node(screen, "Chart range").value, zoomed.value)
        try perform(screen, "Chart range", "Previous")
        XCTAssertEqual(try node(screen, "Chart range").value, zoomed.value)
    }

    func testAnActionFromBeforeAZoomIsIgnored() throws {
        let screen = try open(type: "percent", chart: ", zoomToPie: true")
        let old = try node(screen, "Chart range")
        screen.down(CGPoint(x: 200, y: 100), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 200, y: 100), button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0)
        let value = try node(screen, "Chart range").value
        screen.perform(old, .named, value: 0, text: "")
        XCTAssertEqual(try node(screen, "Chart range").value, value)
    }

    func testALoadingChartSaysSo() throws {
        XCTAssertEqual(try open(chart: ", loading: true").accessNodes().first?.value, "Loading")
        XCTAssertEqual(try open(chart: ", error: \"Unavailable\"").accessNodes().first?.value, "Unavailable")
    }
}
