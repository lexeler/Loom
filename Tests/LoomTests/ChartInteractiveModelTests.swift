import Foundation
@testable import LoomCore
import XCTest

final class ChartInteractiveModelTests: XCTestCase {
    func testDragAndPieZoomUseDifferentRanges() throws {
        var selection = ChartRangeSelection(), motion = ChartMotion()
        var pie: ChartPieZoom?
        func drag(_ range: ClosedRange<Double>) -> ChartInteractiveModel.RangeChange? {
            let type: ChartType = pie == nil ? .line : .pie
            return ChartInteractiveModel.applyInteractiveRange(range, target: pie?.range ?? selection.range, motion: &motion,
                                                               pieZoom: &pie, selection: &selection, dragging: true, type: type,
                                                               rendered: true, options: ChartOptions(), reduceMotion: false)
        }
        let first = try XCTUnwrap(drag(0.1...0.4))
        XCTAssertTrue(first.dragPlot)
        XCTAssertFalse(first.animate)
        XCTAssertNil(drag(0.1...0.4))
        motion.startRange(from: 0...1)
        XCTAssertNotNil(drag(0.1...0.4))
        XCTAssertNil(motion.range)
        pie = ChartPieZoom(data: ChartData(x: [1, 2, 3, 4], series: []), range: 0...1)
        let second = try XCTUnwrap(drag(0.75...1))
        XCTAssertTrue(second.clearHover)
        XCTAssertFalse(second.dragPlot)
        XCTAssertEqual(pie?.selectedIndex, 3)
        XCTAssertEqual(selection.range, 0.1...0.4)
    }

    func testExternalRangeDuringPieZoomUpdatesUnderlyingSelectionOnly() {
        var configured = Value.null, selection = ChartRangeSelection()
        XCTAssertFalse(ChartInteractiveModel.updateRange([0.25, 0.75], configured: &configured, previous: 0...1,
                                                        selection: &selection, options: ChartOptions(), pie: true))
        XCTAssertEqual(selection.range, 0.25...0.75)
        XCTAssertTrue(ChartInteractiveModel.updateRange(.null, configured: &configured, previous: 0.25...0.75,
                                                       selection: &selection, options: ChartOptions(), pie: false))
        XCTAssertEqual(selection.range, 0...1)
    }

    func testVisibilityAndMotionOnReconfigure() {
        let data = ChartData(x: [1], series: ["a", "b"].map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: [1]) })
        var ids: [String]?
        XCTAssertEqual(ChartInteractiveModel.applyInteractiveVisible(["b"], overrideIDs: &ids, series: data.series), [false, true])
        var loading = ChartOptions(), motion = ChartMotion()
        loading.loading = true
        func configure(_ next: ChartData) -> ChartInteractiveModel {
            ChartInteractiveModel(data: data, type: .line, options: loading, nextData: next, nextType: .line,
                                  nextOptions: ChartOptions(), rendered: true, reduceMotion: false, overrideIDs: &ids)
        }
        let change = configure(data)
        XCTAssertTrue(change.reveal)
        XCTAssertEqual(ChartInteractiveModel.visibility(.null, overrideIDs: ids, series: data.series), [false, true])
        XCTAssertEqual(ChartInteractiveModel.visibility(["a"], overrideIDs: ids, series: data.series), [true, false])
        change.configureMotion(&motion, previous: 0...1, target: 0...0.5, pie: false)
        XCTAssertEqual(motion.range, 0...1)
        configure(.empty).configureMotion(&motion, previous: 0...1, target: 0...0.5, pie: false)
        XCTAssertNil(ids)
        XCTAssertNil(motion.range)
    }
}
