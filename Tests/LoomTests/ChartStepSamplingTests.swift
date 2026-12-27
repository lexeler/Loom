import XCTest
import LoomCore

final class ChartStepSamplingTests: XCTestCase {
    private func assertStepPaths(columnValues: [[Double]], file: StaticString = #filePath, line: UInt = #line) {
        let columnX = [50.0, 50.2, 50.6, 50.9]
        let tail = (0...100).map { 60 + Double($0) * 0.4 }
        let data = ChartData(x: [1, 2] + columnX + tail, series: columnValues.enumerated().map { index, values in
            ChartSeries(id: String(index), name: "", color: nil, darkColor: nil,
                        values: [8, 7] + values + Array(repeating: 4, count: tail.count))
        })
        let input = ChartPlotInput(data: data, type: .step, size: CGSize(width: 100, height: 100), scale: 1,
                                   range: 0...1, left: 0...10, right: nil, weights: Array(repeating: 1, count: data.series.count))
        let paths = ChartPlotLayout<ChartPointerStateTests.StepPath>().makePaths(input)

        XCTAssertEqual(paths.map(\.seriesIndex), Array(columnValues.indices), file: file, line: line)
        for (path, values) in zip(paths, columnValues) {
            let starts = [0, 1, 2] + columnX
            let ends = [1, 2] + columnX + [60]
            let expected = zip(zip(starts, ends), [8, 7] + values + [4]).flatMap { interval, value in
                let y = 100 - 10 * value
                return [CGPoint(x: interval.0, y: y), CGPoint(x: interval.1, y: y)]
            }
            XCTAssertTrue(path.stroke, file: file, line: line)
            XCTAssertLessThan(path.path.count, 2 * data.count, file: file, line: line)
            XCTAssertEqual(Array(path.path.prefix(expected.count)), expected, file: file, line: line)
            XCTAssertEqual(path.path.last, CGPoint(x: 100, y: 60), file: file, line: line)
        }
    }

    func testSingleSeriesPreservesStepAcrossSparseGapAndDenseColumn() {
        assertStepPaths(columnValues: [[3, 0, 5, 2]])
    }

    func testSharedColumnsPreserveStepsAndEachSeriesExtrema() {
        assertStepPaths(columnValues: [[3, 0, 5, 2], [4, 9, 1, 6]])
    }
}
