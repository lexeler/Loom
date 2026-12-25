import LoomCore
@testable import LoomUI
import XCTest

final class SegmentsContentTests: XCTestCase {
    private typealias Content = LoomSegmentsContent<String>

    private func content(_ titles: [String] = ["A", "B"], edit: (inout Content) -> Void = { _ in }) -> Content {
        var content = Content()
        content.titles = titles
        content.ink = "text"
        edit(&content)
        return content
    }

    func testOnlyWhatLabelsShowRebuildsThem() {
        let edits: [((inout Content) -> Void, Bool)] = [
            ({ _ in }, false),
            ({ $0.titles[0] = "C" }, true), ({ $0.icons = [["star"], []] }, true), ({ $0.compact = true }, true),
            ({ $0.ink = "white" }, true), ({ $0.inactiveInk = "gray" }, true),
        ]
        for (index, (edit, rebuilds)) in edits.enumerated() {
            var current = content()
            let next = content(edit: edit)
            XCTAssertEqual(current.update(to: next), rebuilds, "\(index)")
            XCTAssertFalse(current.update(to: next), "\(index)")
        }
    }

    func testControlsWithoutIconsKeepNone() {
        XCTAssertEqual(Content.icons([[], []]), [])
        XCTAssertEqual(Content.icons([[], ["star"]]), [[], ["star"]])
    }

    func testAnIconLoadsOncePerScaleAndDropsLateImages() throws {
        var load = LoomSegmentIconLoad()
        let first = try XCTUnwrap(load.begin(scale: 2))
        XCTAssertNil(load.begin(scale: 2))
        XCTAssertEqual(load.generation, first)
        let second = try XCTUnwrap(load.begin(scale: 1))
        XCTAssertNotEqual(first, second)
        load.cancel()
        XCTAssertNotEqual(load.generation, second)
    }
}
