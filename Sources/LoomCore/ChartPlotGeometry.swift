import Foundation

public struct ChartPlotInput {
    public let data: ChartData
    public let type: ChartType
    public let size: CGSize
    public let scale: CGFloat
    public let range: ClosedRange<Double>
    public let left: ClosedRange<Double>
    public let right: ClosedRange<Double>?
    public let weights: [Double]
    public var hoveredIndex: Int? = nil
    public var preview = false

    public init(data: ChartData, type: ChartType, size: CGSize, scale: CGFloat, range: ClosedRange<Double>,
                 left: ClosedRange<Double>, right: ClosedRange<Double>?, weights: [Double],
                 hoveredIndex: Int? = nil, preview: Bool = false) {
        self.data = data
        self.type = type
        self.size = size
        self.scale = scale
        self.range = range
        self.left = left
        self.right = right
        self.weights = weights
        self.hoveredIndex = hoveredIndex
        self.preview = preview
    }
}

public struct ChartSeriesPath<Path> {
    public let seriesIndex: Int
    public let path: Path
    public var stroke = false
    public var underlay: Path? = nil
    public var highlight: Path? = nil
}

public protocol ChartPathBuilder {
    associatedtype Path
    static func polyline(_ points: [CGPoint], closed: Bool) -> Path
    static func outline(_ line: Path, step: Bool) -> Path
    static func underlay(_ line: Path, end: CGPoint, start: CGPoint) -> Path?
    static func rectangles(_ rects: [CGRect]) -> Path
    static func rectangle(_ rect: CGRect) -> Path
}

public final class ChartPlotLayout<Builder: ChartPathBuilder> {
    public typealias ChartPlotPath = ChartSeriesPath<Builder.Path>

    public init() {}

    private static var maximumOutlinedSamples: Int { 128 }

    private struct BarKey: Equatable {
        let data: ChartData
        let type: ChartType
        let size: CGSize
        let columns: Int
        let range: ClosedRange<Double>
        let left: ClosedRange<Double>
        let weights: [Double]
    }

    private struct BarPlot {
        let key: BarKey
        let paths: [ChartPlotPath]
        let slots: [ChartMath.BarSlot]
        let active: [Int]
    }

    private var points: [CGPoint] = []
    private var sampleIndices: [Int] = []
    private var columnRuns: [Range<Int>] = []
    private var barPlot: BarPlot?

    public func makePaths(_ input: ChartPlotInput) -> [ChartPlotPath] {
        let size = input.size
        var paths: [ChartPlotPath] = []
        if input.type != .bars && input.type != .stackedBars {
            barPlot = nil
            paths.reserveCapacity(input.data.series.count)
        }
        let data = input.data
        let leading = input.type.usesTrailingBuckets ? data.stepInterval : 0
        let xStart = data.xMin - leading
        let span = max(1e-9, data.xMax - xStart)
        let lo = xStart + input.range.lowerBound * span
        let hi = xStart + input.range.upperBound * span
        let xScale = size.width / max(1e-9, hi - lo)
        let window = ChartMath.visibleIndexWindow(x: data.x, range: input.range, leadingInterval: leading)
        let columns = max(1, Int(ceil(size.width * input.scale)))

        func map(_ range: ClosedRange<Double>) -> ChartPlotMap { ChartPlotMap(size: size, range: range, left: lo, xScale: xScale) }

        switch input.type {
        case .line, .area, .step:
            let step = input.type == .step
            let stroke = input.preview || window.count > min(columns, Self.maximumOutlinedSamples)
            let sharedColumns = data.series.count > 1 && window.count > columns
                && input.weights.lazy.filter { $0 > 0.005 }.dropFirst().first != nil
            if sharedColumns {
                ChartMath.pixelColumnRuns(x: data.x, window: window, lowerX: lo, upperX: hi, columns: columns, into: &columnRuns)
            }
            for (index, series) in data.series.enumerated() where input.weights[index] > 0.005 {
                let range = index == 1 ? input.right ?? input.left : input.left
                if sharedColumns, !columnRuns.isEmpty, series.values.count >= window.upperBound {
                    ChartMath.pixelColumnSamples(y: series.values, runs: columnRuns, preserveColumnEndpoints: step, into: &sampleIndices)
                } else {
                    ChartMath.pixelColumnSamples(x: data.x, y: series.values, window: window, lowerX: lo, upperX: hi, columns: columns,
                                                 preserveColumnEndpoints: step, into: &sampleIndices)
                }
                map(range).add(sampleIndices, x: data.x, y: series.values, stepInterval: step ? data.stepInterval : nil, to: &points)
                guard let first = points.first, let last = points.last, points.count > 1 else { continue }
                let line = Builder.polyline(points, closed: false)
                let path = stroke ? line : Builder.outline(line, step: step)
                var underlay: Builder.Path?
                if input.type == .area && !input.preview {
                    underlay = Builder.underlay(line, end: CGPoint(x: last.x, y: size.height),
                                                start: CGPoint(x: first.x, y: size.height))
                }
                paths.append(ChartPlotPath(seriesIndex: index, path: path, stroke: stroke, underlay: underlay))
            }

        case .stackedArea, .percent:
            let normalized = input.type == .percent
            let (xs, bands) = ChartMath.decimateStacked(x: data.x, series: data.series, weights: input.weights, window: window, maxBuckets: columns, normalized: normalized)
            let range = normalized ? 0.0...100.0 : input.left
            if xs.count >= 2 {
                let map = map(range), columns = xs.map(map.x)
                for index in bands.indices where input.weights[index] > 0.005 {
                    map.fill(columns, from: index > 0 ? bands[index - 1] : nil, to: bands[index], into: &points)
                    let path = Builder.polyline(points, closed: true)
                    paths.append(ChartPlotPath(seriesIndex: index, path: path))
                }
            }

        case .bars, .stackedBars:
            return makeBarPaths(input, window: window, columns: columns, map: map(input.left))

        case .pie:
            break
        }
        return paths
    }

    private func makeBarPaths(_ input: ChartPlotInput, window: Range<Int>, columns: Int, map: ChartPlotMap) -> [ChartPlotPath] {
        let data = input.data
        let key = BarKey(data: data, type: input.type, size: input.size, columns: columns, range: input.range,
                         left: input.left, weights: input.weights)
        let plot: BarPlot
        if !input.preview, let barPlot, barPlot.key == key {
            plot = barPlot
        } else {
            plot = buildBarPlot(input, key: key, window: window, map: map)
            if !input.preview { barPlot = plot }
        }
        var paths = plot.paths
        guard let index = input.hoveredIndex, data.x.indices.contains(index),
              let slot = Self.barSlot(holding: data.x[index], at: index, in: plot.slots) else { return paths }
        for (path, rects) in map.barRects(input, slots: [slot], active: plot.active).enumerated() {
            if let rect = rects.first { paths[path].highlight = Builder.rectangle(rect) }
        }
        return paths
    }

    private func buildBarPlot(_ input: ChartPlotInput, key: BarKey, window: Range<Int>, map: ChartPlotMap) -> BarPlot {
        let data = input.data
        let slots = ChartMath.barSlots(x: data.x, series: data.series, weights: input.weights, window: window, maxBuckets: key.columns, stepInterval: data.stepInterval)
        let active = data.series.indices.filter { input.weights[$0] > 0.005 }
        let paths = zip(active, map.barRects(input, slots: slots, active: active)).map { ChartPlotPath(seriesIndex: $0, path: Builder.rectangles($1)) }
        return BarPlot(key: key, paths: paths, slots: !input.preview || input.hoveredIndex != nil ? slots : [], active: active)
    }

    private static func barSlot(holding x: Double, at index: Int, in slots: [ChartMath.BarSlot]) -> ChartMath.BarSlot? {
        var lower = 0
        var upper = slots.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if slots[middle].x < x { lower = middle + 1 }
            else { upper = middle }
        }
        guard lower < slots.count else { return nil }
        let slot = slots[lower]
        return slot.index == index || x > slot.x - slot.width ? slot : nil
    }
}

struct ChartPlotMap {
    let height, bottom, yScale, left, xScale: Double

    init(size: CGSize, range: ClosedRange<Double>, left: Double, xScale: Double) {
        height = size.height
        bottom = range.lowerBound
        yScale = size.height / max(1e-9, range.upperBound - range.lowerBound)
        self.left = left
        self.xScale = xScale
    }

    @inline(__always)
    func x(_ x: Double) -> Double { (x - left) * xScale }

    @inline(__always)
    func y(_ y: Double) -> Double { height - (y - bottom) * yScale }

    func add(_ samples: [Int], x xs: [Double], y ys: [Double], stepInterval: Double?, to points: inout [CGPoint]) {
        guard let first = samples.first else { return points.removeAll(keepingCapacity: true) }
        guard let stepInterval else {
            points.resize(to: samples.count, filler: .zero)
            for (i, sample) in samples.enumerated() { points[i] = CGPoint(x: x(xs[sample]), y: y(ys[sample])) }
            return
        }
        points.resize(to: samples.count * 2, filler: .zero)
        var previous = x(xs[first] - stepInterval)
        for (i, sample) in samples.enumerated() {
            let x = x(xs[sample]), y = y(ys[sample])
            points[2 * i] = CGPoint(x: previous, y: y)
            points[2 * i + 1] = CGPoint(x: x, y: y)
            previous = x
        }
    }

    func fill(_ columns: [Double], from low: [Double]?, to high: [Double], into points: inout [CGPoint]) {
        let count = columns.count
        points.resize(to: count * 2, filler: .zero)
        for i in 0..<count { points[i] = CGPoint(x: columns[i], y: y(high[i])) }
        guard let low else {
            let base = y(0)
            for i in 0..<count { points[2 * count - 1 - i] = CGPoint(x: columns[i], y: base) }
            return
        }
        for i in 0..<count { points[2 * count - 1 - i] = CGPoint(x: columns[i], y: y(low[i])) }
    }

    func barRects(_ input: ChartPlotInput, slots: [ChartMath.BarSlot], active: [Int]) -> [[CGRect]] {
        let stacked = input.type == .stackedBars, extra = input.preview ? 0.3 : 0.35, count = Double(active.count)
        let spans = slots.map { slot -> (left: Double, width: Double) in
            let left = x(slot.x - slot.width)
            return (left, max(1, x(slot.x) - left))
        }
        var tops = [(sum: Double, y: Double)](repeating: (0, y(0)), count: stacked ? slots.count : 0)
        return active.enumerated().map { order, index in
            let values = input.data.series[index].values, weight = input.weights[index]
            var rects: [CGRect] = []
            rects.reserveCapacity(slots.count)
            for i in 0..<slots.count {
                let value = max(0, values[slots[i].index]) * weight
                guard value > 0 else { continue }
                let (left, width) = spans[i]
                if stacked {
                    let (sum, bottom) = tops[i], top = y(sum + value)
                    tops[i] = (sum + value, top)
                    rects.append(CGRect(x: left, y: top, width: width + extra, height: max(0.5, bottom - top)))
                } else {
                    let gap: Double = width > 4 ? 1 : 0
                    let barWidth = max(1, (width - gap * (count + 1)) / max(1, count))
                    let top = y(value)
                    rects.append(CGRect(x: left + gap + Double(order) * (barWidth + gap), y: top, width: barWidth, height: max(0.5, height - top)))
                }
            }
            return rects
        }
    }
}

extension Array {
    mutating func resize(to count: Int, filler: Element) {
        if self.count > count { removeLast(self.count - count) } else { append(contentsOf: repeatElement(filler, count: count - self.count)) }
    }
}
