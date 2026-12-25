import XCTest
@testable import LoomCore

final class ChartPreviewStateTests: XCTestCase {
    private let area = CGRect(x: 16, y: 1, width: 200, height: 40)

    private func series(_ ids: [String], value: Double = 1) -> [ChartSeries] {
        ids.map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: [value, 5]) }
    }

    @discardableResult
    private func configure(_ state: inout ChartPreviewState, ids: [String] = ["a", "b"], value: Double = 1, type: ChartType = .line,
                           options: ChartOptions = ChartOptions(), range: Value = .null, visible: Value = .null) -> Bool {
        state.configure(data: ChartData(x: [0, 1], series: series(ids, value: value)), type: type, options: options, range: range, visible: visible)
    }

    private func preview() -> ChartPreviewState {
        var state = ChartPreviewState()
        configure(&state)
        return state
    }

    private func pair(_ lower: Double, _ upper: Double) -> Value { .list([.double(lower), .double(upper)]) }

    func testNewDataOrANewTypeIsAChange() {
        var state = ChartPreviewState()
        XCTAssertTrue(configure(&state))
        XCTAssertFalse(configure(&state))
        XCTAssertTrue(configure(&state, value: 2))
        XCTAssertTrue(configure(&state, value: 2, type: .bars))
        XCTAssertEqual(state.chartType, .bars)
        XCTAssertEqual(state.data.series.map(\.id), ["a", "b"])
    }

    func testVisibilityOverrideResetsOnlyWhenSeriesIDsChange() {
        var state = preview()
        state.applyInteractiveVisible(["a"])
        XCTAssertEqual(state.visibleMask, [true, false])
        state.showPie(ChartPieZoom(data: state.data, range: 0...0.5))
        configure(&state, value: 2)
        XCTAssertFalse(state.isPieZoomed)
        XCTAssertEqual(state.visibleMask, [true, false])
        configure(&state, value: 2, type: .bars, visible: .list([.string("b")]))
        XCTAssertEqual(state.visibleMask, [false, true])
        configure(&state, value: 2, type: .bars)
        XCTAssertEqual(state.visibleMask, [true, false])
        configure(&state, ids: ["b", "a"], value: 2, type: .bars)
        XCTAssertEqual(state.visibleMask, [true, true])
    }

    func testTheGivenRangeAndOptionsApply() {
        var state = ChartPreviewState()
        var options = ChartOptions()
        options.paged = true
        configure(&state, options: options, range: pair(0.2, 0.8))
        XCTAssertEqual(state.options, options)
        XCTAssertEqual(state.range, 0.2...0.8)
        XCTAssertTrue(state.isPaged)
        XCTAssertFalse(state.isPieZoomed)
    }

    func testADragMovesTheRangeUntilItEnds() throws {
        var state = preview()
        state.setInteractiveRange(0.2...0.6)
        XCTAssertNil(state.continueDrag(to: 100, in: area), "no drag has begun")
        XCTAssertNil(state.beginDrag(at: 96, in: area, clicks: 1))
        let moved = try XCTUnwrap(state.continueDrag(to: 116, in: area))
        XCTAssertEqual(moved.lowerBound, 0.3, accuracy: 1e-9)
        XCTAssertEqual(state.range, moved)
        state.endDrag()
        XCTAssertNil(state.continueDrag(to: 156, in: area))
        XCTAssertEqual(state.range, moved)
    }

    func testNewDataStopsTheDragAndADoubleClickShowsEverything() {
        var state = preview()
        state.setInteractiveRange(0.2...0.6)
        XCTAssertNil(state.beginDrag(at: 96, in: area, clicks: 1))
        XCTAssertTrue(configure(&state, value: 4))
        XCTAssertNil(state.continueDrag(to: 116, in: area))
        state.setInteractiveRange(0.2...0.6)
        XCTAssertEqual(state.beginDrag(at: 96, in: area, clicks: 2), 0...1)
        XCTAssertEqual(state.range, 0...1)
        XCTAssertNil(state.continueDrag(to: 116, in: area))
    }

    func testAClickBesideTheWindowBringsItThere() throws {
        var state = preview()
        state.setInteractiveRange(0.2...0.4)
        let moved = try XCTUnwrap(state.beginDrag(at: 176, in: area, clicks: 1))
        XCTAssertEqual(moved.lowerBound, 0.7, accuracy: 1e-9)
        XCTAssertEqual(state.range, moved)
    }

    func testPagesAndCursorsFollowThePieDay() {
        var state = preview()
        XCTAssertNil(state.selectAdjacentPage(1))
        state.setInteractiveRange(0.4...0.9)
        XCTAssertEqual(state.cursor(at: CGPoint(x: 96, y: 10), in: area), "resizeLeftRight")
        XCTAssertNil(state.cursor(at: CGPoint(x: 96, y: 60), in: area))
        state.showPie(ChartPieZoom(data: state.data, range: 0...0.5))
        XCTAssertEqual(state.range, 0...0.5)
        XCTAssertTrue(state.isPaged)
        XCTAssertEqual(state.selectAdjacentPage(1), 0.5...1)
        XCTAssertEqual(state.range, 0.5...1)
        XCTAssertNil(state.selectAdjacentPage(1))
        XCTAssertEqual(state.cursor(at: CGPoint(x: 210, y: 10), in: area), "openHand")
        XCTAssertEqual(state.cursor(at: CGPoint(x: 40, y: 10), in: area), "pointingHand")
    }

    func testADragInAPieStaysOnItsDays() throws {
        var state = preview()
        state.showPie(ChartPieZoom(data: state.data, range: 0...0.5))
        XCTAssertNil(state.beginDrag(at: 116, in: area, clicks: 1))
        XCTAssertEqual(try XCTUnwrap(state.continueDrag(to: 196, in: area)), 0.5...1)
        XCTAssertEqual(state.range, 0.5...1)
        state.setInteractiveRange(0...0.5)
        XCTAssertEqual(state.beginDrag(at: 146, in: area, clicks: 1), 0.5...1)
    }

    func testAHandleStopsAtTheSmallestRange() throws {
        var options = ChartOptions()
        options.minRange = 0.5
        var state = ChartPreviewState()
        configure(&state, options: options, range: pair(0.2, 0.8))
        XCTAssertNil(state.beginDrag(at: 176, in: area, clicks: 1))
        let moved = try XCTUnwrap(state.continueDrag(to: 36, in: area))
        XCTAssertEqual(moved.upperBound, 0.7, accuracy: 1e-9)
        XCTAssertEqual(moved.lowerBound, 0.2)
    }

    func testAPieKeepsTheRangeOfTheStripForItsEnd() {
        var state = preview()
        state.setInteractiveRange(0.1...0.4)
        state.showPie(ChartPieZoom(data: state.data, range: 0...0.5))
        state.setInteractiveRange(0.5...1)
        configure(&state, range: .null)
        XCTAssertEqual(state.range, 0.5...1)
        XCTAssertFalse(state.updateRange(pair(0.2, 0.8)))
        XCTAssertEqual(state.range, 0.5...1)
        state.showPie(nil)
        XCTAssertFalse(state.isPieZoomed)
        XCTAssertEqual(state.range, 0.2...0.8)
        state.setInteractiveRange(0.1...0.4)
        state.showPie(ChartPieZoom(data: state.data, range: 0...0.5))
        state.setInteractiveRange(0.5...1)
        state.showPie(nil)
        XCTAssertEqual(state.range, 0.1...0.4)
    }

    func testABoundRangeMovesTheStripOnceForEachNewValue() {
        var state = preview()
        XCTAssertTrue(state.updateRange(pair(0.2, 0.8)))
        XCTAssertEqual(state.range, 0.2...0.8)
        state.setInteractiveRange(0.1...0.4)
        XCTAssertFalse(state.updateRange(pair(0.2, 0.8)))
        XCTAssertEqual(state.range, 0.1...0.4)
        XCTAssertTrue(state.updateRange(pair(0.3, 0.7)))
        XCTAssertEqual(state.range, 0.3...0.7)
        XCTAssertFalse(state.updateRange(.list([.double(0.3), .double(0.7), .double(1)])))
        XCTAssertTrue(state.updateRange(.null))
        XCTAssertEqual(state.range, 0...1)
    }

    func testVoiceOverStepsMoveTheRange() {
        var options = ChartOptions()
        options.minRange = 0.5
        var state = ChartPreviewState()
        configure(&state, options: options, range: pair(0.2, 0.8))
        XCTAssertNil(state.take(.series(0)))
        XCTAssertNil(state.take(.page(1)))
        XCTAssertEqual(state.take(.period(.shorter)), 0.25...0.75)
        XCTAssertEqual(state.range, 0.25...0.75)
        XCTAssertEqual(state.take(.period(.whole)), 0...1)
        state.showPie(ChartPieZoom(data: state.data, range: 0...0.5))
        XCTAssertEqual(state.take(.page(1)), 0.5...1)
    }

    func testThePlotOfTheStripIsDrawnAgainForAPie() {
        var state = preview()
        var key: ChartPreviewPlotKey<Bool>?
        func step() -> (type: ChartType, count: Int, mask: [Bool])? {
            guard case let .draw(input) = state.plotStep(replacing: &key, size: CGSize(width: 100, height: 40), scale: 2, space: false,
                                                         themeIdentity: 0) else { return nil }
            return (input.type, input.data.count, input.weights.map { $0 > 0 })
        }
        XCTAssertEqual(step()?.type, .line)
        XCTAssertNil(step())
        state.applyInteractiveVisible(["a"])
        XCTAssertEqual(step()?.mask, [true, false])
        state.showPie(ChartPieZoom(data: ChartData(x: [0], series: series(["a", "b"])), range: 0...1))
        key = nil
        let zoomed = step()
        XCTAssertEqual(zoomed?.type, .stackedBars)
        XCTAssertEqual(zoomed?.count, 1)
        state.showPie(nil)
        XCTAssertEqual(step()?.count, 2)
    }

    func testTheStripOfAChartWithTwoScalesKeepsBoth() {
        var options = ChartOptions()
        options.dualAxis = true
        var state = ChartPreviewState()
        configure(&state, options: options)
        var key: ChartPreviewPlotKey<Bool>?
        guard case let .draw(input) = state.plotStep(replacing: &key, size: CGSize(width: 100, height: 40), scale: 2, space: false,
                                                     themeIdentity: 0) else { return XCTFail() }
        XCTAssertNotNil(input.right)
    }
}
