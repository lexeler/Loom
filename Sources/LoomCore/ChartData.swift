import CLoomBridge
import Foundation
import LoomBridge

struct ChartObject: Equatable {
    private let kept: LoomBridgeObject?
    var id: UInt64 { kept?.id ?? 0 }

    init(_ answer: LoomBridgeAnswer?) { kept = answer.flatMap { try? LoomBridgeObject($0) } }

    static func == (_: Self, _: Self) -> Bool { true }

    func fill<Number>(_ numbers: inout [Number], _ work: (UInt64, inout [Number]) -> UInt32) -> Bool {
        withExtendedLifetime(kept) { work(id, &numbers) } == LOOM_BRIDGE_DONE
    }
}

public struct ChartSeries: Equatable {
    public let id: String
    public let name: String
    public let color: ColorRef?
    public let darkColor: ColorRef?
    public let values: [Double]
    let kept: ChartObject

    public init(id: String, name: String, color: ColorRef?, darkColor: ColorRef?, values: [Double]) {
        self.id = id
        self.name = name
        self.color = color
        self.darkColor = darkColor
        self.values = values
        kept = ChartObject(values.isEmpty ? nil : loom_charts_series(values, values.count))
    }
}

public struct ChartData: Equatable {
    static let seriesLimit = 256
    let kept: ChartObject
    public let x: [Double]
    public let series: [ChartSeries]
    public let xMin: Double
    public let xMax: Double
    public let stepInterval: Double
    public let isSyntheticX: Bool

    public var count: Int { x.count }
    public var isEmpty: Bool { x.isEmpty || series.isEmpty }

    public func leadingInterval(for type: ChartType) -> Double { type.leadingInterval(step: stepInterval) }
    public func plotXMin(for type: ChartType) -> Double { xMin - leadingInterval(for: type) }

    public init(x: [Double], series: [ChartSeries], isSyntheticX: Bool = false) {
        self.x = x
        self.series = series
        self.isSyntheticX = isSyntheticX
        let ids = series.map(\.kept.id)
        kept = ChartObject(ids.isEmpty ? nil : loom_charts_data(x, x.count, ids, ids.count))
        self.xMin = x.first ?? 0
        self.xMax = x.last ?? 0
        if x.count >= 2, let first = x.first, let last = x.last {
            let d = x[1] - x[0]
            if d > 0 && d.isFinite {
                self.stepInterval = d
            } else {
                let span = (last - first) / Double(x.count - 1)
                self.stepInterval = span > 0 && span.isFinite ? span : 1
            }
        } else {
            self.stepInterval = 1
        }
    }

    public static let empty = ChartData(x: [], series: [], isSyntheticX: true)

    public static func parse(x xValue: Value, series seriesValue: Value, includeValues: Bool = true) -> ChartData {
        parse(x: xValue, series: seriesValue, includeValues: includeValues, reusing: nil)
    }

    fileprivate static func parse(x xValue: Value, series seriesValue: Value, includeValues: Bool,
                                  reusing previous: (items: [Value], data: ChartData)?) -> ChartData {
        let items = (seriesValue.asList ?? []).prefix(seriesLimit)
        var xs: [Double] = []
        var order: [Int]?
        var synthetic = !includeValues
        if includeValues {
            if case let .list(rawX) = xValue, !rawX.isEmpty {
                xs = rawX.map(sampleValue)
                if zip(xs, xs.dropFirst()).contains(where: { $0 > $1 }) {
                    let sorted = xs.indices.sorted { xs[$0] < xs[$1] }
                    xs = sorted.map { xs[$0] }
                    order = sorted
                }
            } else {
                let largestSeries = items.reduce(0) { maximum, item in
                    guard case let .record(rec) = item, let values = rec["values"]?.asList else { return maximum }
                    return max(maximum, values.count)
                }
                if largestSeries > 0 {
                    synthetic = true
                    xs = (0..<largestSeries).map(Double.init)
                }
            }
        }

        var parsedSeries: [ChartSeries] = []
        parsedSeries.reserveCapacity(items.count)
        for (idx, item) in items.enumerated() {
            guard case let .record(rec) = item else { continue }
            if let previous, previous.data.count == xs.count, idx < previous.data.series.count,
               idx < previous.items.count, case let .record(old) = previous.items[idx], rec.sameStorage(as: old) {
                parsedSeries.append(previous.data.series[idx])
                continue
            }
            let id = rec["id"]?.asString ?? "y\(idx)"
            let name = rec["name"]?.asString ?? rec["title"]?.asString ?? id
            let color = rec["color"].flatMap(ColorRef.init)
            let darkColor = rec["darkColor"].flatMap(ColorRef.init)
            let values = includeValues ? alignedValues(rec["values"]?.asList ?? [], count: xs.count, order: order) : []
            parsedSeries.append(ChartSeries(id: id, name: name, color: color, darkColor: darkColor, values: values))
        }
        return ChartData(x: xs, series: parsedSeries, isSyntheticX: synthetic)
    }

    private static func alignedValues(_ raw: [Value], count: Int, order: [Int]?) -> [Double] {
        if let order {
            if raw.count >= count { return order.map { sampleValue(raw[$0]) } }
            return order.map { $0 < raw.count ? sampleValue(raw[$0]) : 0 }
        }
        var values = raw.prefix(count).map(sampleValue)
        if values.count < count { values.append(contentsOf: repeatElement(0, count: count - values.count)) }
        return values
    }

    private static func sampleValue(_ value: Value) -> Double {
        guard let number = value.asDouble, number.isFinite else { return 0 }
        return max(-1e100, min(1e100, number))
    }
}
