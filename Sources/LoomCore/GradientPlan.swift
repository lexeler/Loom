import Foundation
import LoomGeometry

public struct LoomGradientPlan: Equatable {
    public enum Kind: Equatable {
        case axial, radial, conic
    }

    public let kind: Kind
    public let startPoint: CGPoint
    public let endPoint: CGPoint
    public let locations: [Double]?
    public let conicAngle: Double

    public init(_ record: LoomRecord, colorCount: Int) {
        if case let .list(stops)? = record["stops"] ?? record["locations"], stops.count == colorCount {
            let parsed = stops.compactMap(\.asFiniteDouble)
            locations = parsed.count == colorCount ? parsed : nil
        } else {
            locations = nil
        }
        switch record["type"]?.text {
        case "radial":
            kind = .radial
            (startPoint, endPoint) = Self.radialPoints(record)
            conicAngle = 0
        case "conic":
            kind = .conic
            let center = Self.unitPoint(record["center"]) ?? Self.unitPoint(record["start"]) ?? CGPoint(x: 0.5, y: 0.5)
            startPoint = center
            if record["startAngle"] == nil, let end = Self.unitPoint(record["end"]) {
                (endPoint, conicAngle) = (end, atan2(Double(end.y - center.y), Double(end.x - center.x)))
            } else {
                let angle = Self.normalizedConicAngle(record["startAngle"]?.asDouble ?? 0)
                (endPoint, conicAngle) = (Self.conicEnd(center, angle: CGFloat(angle)), angle)
            }
        default:
            kind = .axial
            if let a = Self.unitPoint(record["start"]), let b = Self.unitPoint(record["end"]) {
                (startPoint, endPoint) = (a, b)
            } else {
                (startPoint, endPoint) = Self.gradientPoints(angle: Self.number(record["angle"]) ?? 90)
            }
            conicAngle = 0
        }
    }

    public static func number(_ value: Value?) -> CGFloat? { value?.asCoordinate }

    public static func unitPoint(_ value: Value?) -> CGPoint? {
        guard case let .list(xy)? = value, xy.count == 2,
              let x = xy[0].asDouble, let y = xy[1].asDouble,
              x.isFinite, y.isFinite, Float(x).isFinite, Float(y).isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }

    public static func radialPoints(_ record: LoomRecord) -> (CGPoint, CGPoint) {
        (unitPoint(record["start"]) ?? CGPoint(x: 0.5, y: 0.5), unitPoint(record["end"]) ?? CGPoint(x: 1, y: 1))
    }

    public static func normalizedConicAngle(_ angle: Double) -> Double {
        angle.isFinite && angle.truncatingRemainder(dividingBy: 2 * .pi) != 0 ? atan2(sin(angle), cos(angle)) : 0
    }

    public static func conicEnd(_ center: CGPoint, angle: CGFloat) -> CGPoint {
        CGPoint(x: center.x + cos(angle) / 2, y: center.y + sin(angle) / 2)
    }

    public static func gradientPoints(angle: CGFloat) -> (CGPoint, CGPoint) {
        let r = angle * .pi / 180, dx = cos(r) / 2, dy = sin(r) / 2
        return (CGPoint(x: 0.5 - dx, y: 0.5 - dy), CGPoint(x: 0.5 + dx, y: 0.5 + dy))
    }

    public static func orderedStops<Color>(stops: [Double]?, colors: [Color]) -> (stops: [Double], colors: [Color]) {
        var resolved = colors.count == 1 ? [colors[0], colors[0]] : colors
        var places = stops ?? []
        if places.count != resolved.count { places = resolved.count > 1 ? resolved.indices.map { Double($0) / Double(resolved.count - 1) } : [] }
        if zip(places, places.dropFirst()).contains(where: { $0 > $1 }) {
            let order = places.indices.sorted { (places[$0], $0) < (places[$1], $1) }
            (places, resolved) = (order.map { places[$0] }, order.map { resolved[$0] })
        }
        return (places, resolved)
    }
}
