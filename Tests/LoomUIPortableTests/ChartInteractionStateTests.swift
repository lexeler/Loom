import LoomCore
@testable import LoomUI
import XCTest

final class ChartInteractionStateTests: XCTestCase {
    private func data(_ ids: [String] = ["a", "b"], count: Int = 10, top: Double = 100) -> ChartData {
        ChartData(x: (0..<count).map(Double.init), series: ids.enumerated().map { index, id in
            ChartSeries(id: id, name: id, color: nil, darkColor: nil, values: (0..<count).map { Double($0 + 1) * top / Double(count * (index + 1)) })
        })
    }

    private func options(_ edit: (inout ChartOptions) -> Void = { _ in }) -> ChartOptions {
        var options = ChartOptions()
        edit(&options)
        return options
    }

    @discardableResult
    private func show(_ state: inout ChartInteractionState, _ data: ChartData, _ type: ChartType = .line, _ options: ChartOptions = ChartOptions(),
                      range: Value = .null, visible: Value = .null, still: Bool = false) -> Bool {
        let change = state.prepare(data: data, type: type, options: options, reduceMotion: still)
        state.configure(change, data: data, type: type, options: options, range: range, visible: visible)
        let moves = state.aim(plotHeight: 200, animate: change.animate)
        state.markRendered()
        return moves
    }

    private func finish(_ state: inout ChartInteractionState) {
        for _ in 0..<200 { state.motion.advance(by: 0.05, toward: state.targetRange, pie: state.pieHover) }
    }

    private func percentWithOpenPie() throws -> ChartInteractionState {
        var state = ChartInteractionState()
        show(&state, data(), .percent, options { $0.zoomToPie = true }, range: [0.2, 0.8])
        guard case let .openPie(zoom) = ChartClick.onPlot(index: 5, data: state.data, type: state.type, options: state.options) else {
            throw XCTSkip("the click opens no pie")
        }
        state.showPie(zoom)
        return state
    }

    func testTheFirstPictureStandsStillAndLaterOnesMove() {
        var state = ChartInteractionState()
        XCTAssertFalse(show(&state, data()))
        XCTAssertEqual(state.motion.weights, [1, 1])
        let shown = state.viewport
        XCTAssertFalse(show(&state, data()), "nothing changed")
        XCTAssertTrue(show(&state, data(top: 1000)))
        XCTAssertEqual(state.viewport.left, shown.left)
        XCTAssertNotEqual(state.viewport.leftTicks, shown.leftTicks)
        finish(&state)
        XCTAssertGreaterThan(state.viewport.left.upperBound, shown.left.upperBound)
        XCTAssertFalse(show(&state, data(), still: true), "Reduce Motion")
        XCTAssertEqual(state.viewport, shown)
    }

    func testANewRangeMovesFromTheShownOneAndNewDataJumps() {
        var state = ChartInteractionState()
        show(&state, data(), range: [0, 0.5])
        XCTAssertTrue(show(&state, data(), range: [0.5, 1]))
        XCTAssertEqual(state.range, 0...0.5)
        XCTAssertEqual(state.targetRange, 0.5...1)
        show(&state, data(top: 90), range: [0.2, 0.7])
        XCTAssertEqual(state.range, 0.2...0.7)
    }

    func testABoundRangeIsTakenOnceAndAnimatesOnlyAfterTheFirstPicture() {
        var state = ChartInteractionState()
        XCTAssertEqual(state.updateRange([0.1, 0.4], reduceMotion: false), false)
        XCTAssertEqual(state.range, 0.1...0.4)
        XCTAssertNil(state.updateRange([0.1, 0.4], reduceMotion: false))
        show(&state, data(), range: [0.1, 0.4])
        XCTAssertNil(state.updateRange(.record(["min": 0.1, "max": 0.4]), reduceMotion: false), "the same range in other words")
        XCTAssertEqual(state.updateRange([0.5, 0.9], reduceMotion: true), false)
        XCTAssertEqual(state.range, 0.5...0.9)
        XCTAssertEqual(state.updateRange([0, 0.4], reduceMotion: false), true)
        XCTAssertEqual(state.range, 0.5...0.9)
        XCTAssertEqual(state.targetRange, 0...0.4)
    }

    func testADragStopsTheMotionOfTheRangeAndRedrawsOnlyThePlot() throws {
        var state = ChartInteractionState()
        XCTAssertFalse(try XCTUnwrap(state.select(0.1...0.6, dragging: true, reduceMotion: false)).dragPlot, "nothing is drawn yet")
        show(&state, data(), range: [0, 0.5])
        XCTAssertNil(state.select(0...0.5, dragging: true, reduceMotion: false))
        XCTAssertEqual(state.updateRange([0.5, 1], reduceMotion: false), true)
        let drag = try XCTUnwrap(state.select(0.5...1, dragging: true, reduceMotion: false))
        XCTAssertTrue(drag.dragPlot)
        XCTAssertFalse(drag.animate)
        XCTAssertEqual(state.range, 0.5...1)
        let jump = try XCTUnwrap(state.select(0.2...0.4, dragging: false, reduceMotion: false))
        XCTAssertFalse(jump.dragPlot)
        XCTAssertTrue(jump.animate)
        show(&state, data(), range: [0.5, 1])
        XCTAssertEqual(state.targetRange, 0.2...0.4, "the document repeats its old range")
        show(&state, data(), range: [0, 1])
        XCTAssertEqual(state.targetRange, 0...1)
    }

    func testPickedSeriesStayUntilTheSeriesAreOthers() {
        var state = ChartInteractionState()
        show(&state, data())
        state.pick(["b"])
        XCTAssertEqual(state.visibleMask, [false, true])
        show(&state, data(top: 50))
        XCTAssertEqual(state.visibleMask, [false, true])
        show(&state, data(top: 50), visible: .list(["a"]))
        XCTAssertEqual(state.visibleMask, [true, false])
        show(&state, data(top: 50))
        XCTAssertEqual(state.visibleMask, [false, true])
        show(&state, data(["a", "c"]))
        XCTAssertEqual(state.visibleMask, [true, true])
    }

    func testAHiddenSeriesFadesUnlessTheWeightsAreLeftAlone() {
        var state = ChartInteractionState()
        show(&state, data())
        state.pick(["a"])
        XCTAssertFalse(state.aim(plotHeight: 200, animate: true, syncWeights: false))
        XCTAssertEqual(state.motion.targetWeights, [1, 1])
        XCTAssertTrue(state.aim(plotHeight: 200, animate: state.animates(reduceMotion: false)))
        XCTAssertEqual(state.motion.weights, [1, 1])
        XCTAssertEqual(state.motion.targetWeights, [1, 0])
        XCTAssertFalse(state.aim(plotHeight: 200, animate: false))
        XCTAssertEqual(state.motion.weights, [1, 0])
    }

    func testTheTicksFollowTheHeightAndTheCurrency() {
        var state = ChartInteractionState()
        show(&state, data())
        XCTAssertEqual(state.scaleHeight, 200)
        let tall = state.viewport.leftTicks
        XCTAssertFalse(state.aim(plotHeight: 60, animate: false))
        XCTAssertEqual(state.scaleHeight, 60)
        XCTAssertLessThan(state.viewport.leftTicks.count, tall.count)
        show(&state, data(), .line, options { ($0.currency, $0.rate) = ("TON", 2) })
        XCTAssertFalse(state.viewport.rightTicks.isEmpty)
        show(&state, data())
        XCTAssertEqual(state.viewport.leftTicks, tall)
        XCTAssertTrue(state.viewport.rightTicks.isEmpty)
    }

    func testAPieDayHasItsOwnRangeAndLeavesTheOverviewAlone() throws {
        var state = try percentWithOpenPie()
        XCTAssertEqual(state.type, .pie)
        XCTAssertTrue(state.isZoomed)
        let day = try XCTUnwrap(state.pieZoom?.selectedIndex)
        XCTAssertNil(state.updateRange([0.1, 0.9], reduceMotion: false))
        let paged = try XCTUnwrap(state.select(ChartMath.pagedRange(index: 0, count: 7), dragging: true, reduceMotion: false))
        XCTAssertTrue(paged.clearHover)
        XCTAssertFalse(paged.dragPlot)
        XCTAssertNotEqual(state.pieZoom?.selectedIndex, day)
        state.showPie(nil)
        XCTAssertEqual(state.type, .percent)
        XCTAssertFalse(state.isZoomed)
        XCTAssertEqual(state.range, 0.1...0.9)
    }

    func testOnlyNewDataOrANewTypeClosesThePie() throws {
        var state = try percentWithOpenPie()
        let zoomToPie = state.options
        show(&state, data(), .percent, zoomToPie, range: [0.3, 0.6])
        XCTAssertNotNil(state.pieZoom)
        XCTAssertFalse(state.prepare(data: data(), type: .percent, options: ChartOptions(), reduceMotion: false).changedData)
        XCTAssertNotNil(state.pieZoom)
        XCTAssertTrue(state.prepare(data: data(), type: .line, options: zoomToPie, reduceMotion: false).changedData)
        XCTAssertNil(state.pieZoom)
        XCTAssertEqual(state.chartType, .percent, "the old chart stays until the hover is gone")
        XCTAssertEqual(state.range, 0.3...0.6)
    }

    private let plot = CGRect(x: 0, y: 0, width: 300, height: 200)
    private let centre = CGPoint(x: 150, y: 100)

    func testNewDataUnderARestingPointerGetsItsPlaceAgain() throws {
        var state = ChartInteractionState()
        show(&state, data(), .line)
        XCTAssertEqual(state.hover(at: centre, plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
        XCTAssertNil(state.lookAgain(plotRect: plot, presentedRange: nil))
        let next = data(count: 20)
        let change = state.prepare(data: next, type: .line, options: ChartOptions(), reduceMotion: true)
        XCTAssertTrue(change.changedData)
        XCTAssertTrue(state.clearHover())
        state.configure(change, data: next, type: .line, options: ChartOptions(), range: .null, visible: .null)
        XCTAssertNil(state.pointer.index)
        XCTAssertEqual(state.lookAgain(plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
        XCTAssertNotNil(state.pointer.index)
        XCTAssertNil(state.lookAgain(plotRect: plot, presentedRange: nil))
    }

    func testANewRangeUnderARestingPointerNamesTheDayThatLiesThereNow() throws {
        var state = ChartInteractionState()
        show(&state, data(), .line)
        _ = state.hover(at: centre, plotRect: plot, presentedRange: nil)
        let before = try XCTUnwrap(state.pointer.index)
        XCTAssertNotNil(state.select(0.5...0.9, dragging: false, reduceMotion: true))
        finish(&state)
        XCTAssertEqual(state.lookAgain(plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
        XCTAssertGreaterThan(try XCTUnwrap(state.pointer.index), before)
        XCTAssertNil(state.lookAgain(plotRect: plot, presentedRange: nil))
    }

    func testARangeOfTheDocumentUnderARestingPointerGetsItsPlaceAgain() throws {
        var state = ChartInteractionState()
        show(&state, data(), .line)
        _ = state.hover(at: centre, plotRect: plot, presentedRange: nil)
        let before = try XCTUnwrap(state.pointer.index)
        XCTAssertNotNil(state.updateRange([0.5, 0.9], reduceMotion: true))
        finish(&state)
        XCTAssertEqual(state.lookAgain(plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
        XCTAssertGreaterThan(try XCTUnwrap(state.pointer.index), before)
    }

    func testAPieThatOpensOrClosesUnderARestingPointerGetsItsPlaceAgain() throws {
        var state = ChartInteractionState()
        show(&state, data(), .percent, options { $0.zoomToPie = true }, range: [0.2, 0.8])
        _ = state.hover(at: centre, plotRect: plot, presentedRange: nil)
        guard case let .openPie(zoom) = ChartClick.onPlot(index: 5, data: state.data, type: state.type, options: state.options) else {
            throw XCTSkip("the click opens no pie")
        }
        state.showPie(zoom)
        XCTAssertFalse(state.pointer.isOnChart)
        _ = state.cutPie()
        XCTAssertNotNil(state.lookAgain(plotRect: plot, presentedRange: nil))
        XCTAssertNotNil(state.pointer.pieSlice)
        state.showPie(nil)
        state.dropPie()
        XCTAssertFalse(state.pointer.isOnChart)
        XCTAssertEqual(state.lookAgain(plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
    }

    func testAChartThatIsReadyUnderARestingPointerGetsItsPlaceAgain() throws {
        var state = ChartInteractionState()
        show(&state, .empty, .line)
        XCTAssertEqual(state.hover(at: centre, plotRect: plot, presentedRange: nil), .unchanged)
        XCTAssertFalse(state.pointer.isOnChart)
        show(&state, data(), .line)
        XCTAssertEqual(state.lookAgain(plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
    }

    func testAChartThatStopsLoadingUnderARestingPointerGetsItsPlaceAgain() throws {
        var state = ChartInteractionState()
        show(&state, data(), .line, options { $0.loading = true })
        XCTAssertEqual(state.hover(at: centre, plotRect: plot, presentedRange: nil), .unchanged)
        XCTAssertEqual(state.lookAgain(plotRect: plot, presentedRange: nil), .unchanged)
        show(&state, data(), .line)
        XCTAssertEqual(state.lookAgain(plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
        XCTAssertNil(state.lookAgain(plotRect: plot, presentedRange: nil))
    }

    func testAPointerOutsideOfTheChartGetsNoPlaceWhenDataArrives() throws {
        var state = ChartInteractionState()
        show(&state, data(), .line)
        _ = state.hover(at: centre, plotRect: plot, presentedRange: nil)
        XCTAssertEqual(state.hover(at: nil, plotRect: plot, presentedRange: nil), .cleared)
        show(&state, data(count: 20), .line)
        XCTAssertNil(state.lookAgain(plotRect: plot, presentedRange: nil))
        XCTAssertFalse(state.pointer.isOnChart)
    }

    func testOpeningAPieStopsTheRangeAndForgetsThePointer() throws {
        var state = ChartInteractionState()
        let plot = CGRect(x: 0, y: 0, width: 300, height: 200)
        show(&state, data(), .percent)
        XCTAssertEqual(state.hover(at: CGPoint(x: 150, y: 100), plotRect: plot, presentedRange: nil), .cartesian(redrawsBars: false))
        XCTAssertNotNil(state.pointer.index)
        XCTAssertEqual(state.updateRange([0, 0.5], reduceMotion: false), true)
        state.showPie(ChartPieZoom(around: 3, in: state.data))
        XCTAssertNil(state.pointer.index)
        XCTAssertNil(state.motion.range)
        XCTAssertFalse(state.clearHover())
    }

    func testClosingAPieLeavesARangeThatStillMovesAlone() throws {
        var state = ChartInteractionState()
        show(&state, data(), .percent)
        XCTAssertEqual(state.updateRange([0, 0.5], reduceMotion: false), true)
        state.showPie(ChartPieZoom(around: 3, in: state.data))
        XCTAssertNil(state.motion.range)
        state.motion.startRange(from: 0.2...0.7)
        let moving = try XCTUnwrap(state.motion.range)
        state.showPie(nil)
        XCTAssertEqual(state.motion.range, moving)
        XCTAssertNil(state.pieZoom)
    }

    func testTheHoverFollowsTheRangeOnScreen() {
        var state = ChartInteractionState()
        let plot = CGRect(x: 0, y: 0, width: 300, height: 200), left = CGPoint(x: 0, y: 100)
        show(&state, data(), range: [0, 0.5])
        XCTAssertEqual(state.updateRange([0.5, 1], reduceMotion: false), true)
        _ = state.hover(at: left, plotRect: plot, presentedRange: nil)
        XCTAssertEqual(state.pointer.index, 0)
        _ = state.hover(at: left, plotRect: plot, presentedRange: 1...1.0001)
        XCTAssertEqual(state.pointer.index, 9)
        XCTAssertTrue(state.clearHover())
        XCTAssertFalse(state.clearHover())
    }

    func testAHoveredSlicePopsOutAtOnceWithoutAnimation() throws {
        var state = try percentWithOpenPie()
        XCTAssertFalse(state.aim(plotHeight: 200, animate: false))
        let slices = state.cutPie()
        XCTAssertEqual(slices.count, 2)
        XCTAssertEqual(state.motion.piePop, [0, 0])
        let plot = CGRect(x: 0, y: 0, width: 200, height: 200)
        guard case let .pie(hover) = state.hover(at: CGPoint(x: 140, y: 110), plotRect: plot, presentedRange: nil) else { return XCTFail("no slice") }
        let slice = try XCTUnwrap(hover.slice)
        XCTAssertTrue(state.popSlice(hover, reduceMotion: false))
        XCTAssertEqual(state.motion.piePop, [0, 0])
        XCTAssertTrue(state.aim(plotHeight: 200, animate: true))
        XCTAssertFalse(state.popSlice(hover, reduceMotion: true))
        XCTAssertEqual(state.motion.piePop[slice], 1)
        XCTAssertFalse(state.aim(plotHeight: 200, animate: true))
        XCTAssertTrue(state.clearHover())
        finish(&state)
        XCTAssertEqual(state.motion.piePop, [0, 0])
    }

    func testSlicesFollowTheDayAndTheShownSeries() throws {
        var state = try percentWithOpenPie()
        let first = state.cutPie()
        XCTAssertEqual(state.pieSlices, first)
        state.pick(["b"])
        XCTAssertFalse(state.aim(plotHeight: 200, animate: false))
        XCTAssertEqual(state.cutPie().map(\.seriesIndex), [1])
        XCTAssertEqual(state.motion.piePop, [0])
        state.dropPie()
        XCTAssertTrue(state.pieSlices.isEmpty)
        XCTAssertEqual(state.pieHover, ChartMotion.PieHover(sliceCount: 0, slice: nil))
    }

    func testAPieThatIsGoneTakesItsPoppedSliceAlong() throws {
        var state = try percentWithOpenPie()
        XCTAssertFalse(state.aim(plotHeight: 200, animate: false))
        let count = state.cutPie().count
        XCTAssertFalse(state.popSlice(ChartMotion.PieHover(sliceCount: count, slice: 1), reduceMotion: true))
        XCTAssertEqual(state.motion.piePop, [0, 1])
        state.dropPie()
        XCTAssertFalse(state.aim(plotHeight: 200, animate: true))
        XCTAssertEqual(state.cutPie().count, count)
        XCTAssertEqual(state.motion.piePop, [0, 0])
    }
}
