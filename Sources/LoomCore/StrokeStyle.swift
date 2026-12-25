public struct LoomStrokeDash: Hashable {
    public let pattern: [Double]
    public let phase: Double

    public init(pattern: [Double], phase: Double) {
        self.pattern = pattern
        self.phase = phase
    }

    public init?(_ value: Value) {
        let list: [Value]?
        switch value {
        case let .list(lengths):
            list = lengths
            phase = 0
        case let .record(fields):
            list = (fields["pattern"] ?? fields["value"])?.asList
            phase = Double(fields["phase"]?.asCoordinate ?? 0)
        default: return nil
        }
        guard let list, !list.isEmpty else { return nil }
        pattern = list.map { max(0, Double($0.asCoordinate ?? 0)) }
    }

    public static func borderIntervals(_ pattern: [Double]) -> [Double]? {
        guard pattern.contains(0) else { return pattern }
        var intervals: [Double] = []
        for _ in 0..<(pattern.count.isMultiple(of: 2) ? 1 : 2) {
            for length in pattern {
                if intervals.count >= 2, intervals.last == 0 {
                    intervals.removeLast()
                    intervals[intervals.count - 1] += length
                } else {
                    intervals.append(length)
                }
            }
        }
        if intervals.count == 2 {
            if intervals[1] == 0 { return [] }
            if intervals[0] == 0 { return nil }
        }
        return intervals
    }
}

public enum LoomBoxBorder {
    public static func usesStroke(_ element: Element) -> Bool {
        let s = element.style
        guard element.kind != .segments, s.pathData.isEmpty, s.borderSides.isNull, s.borderWidth > 0 else { return false }
        if LoomStrokeDash(s.dash) != nil { return true }
        guard element.kind != .circle, case let .record(fields) = s.corners, let corners = LoomCornerGeometry(s.corners, fallback: s.cornerRadius) else { return false }
        let curve = fields["curve"]?.asString
        if curve == "drawn" { return true }
        return corners.uniform.map { curve == "path" && $0 > 0 } ?? true
    }
}

public struct LoomStrokeOverride: Equatable {
    public let trim: StrokeTrim
    public let dash: LoomStrokeDash?
    public let cap: String
    public let join: String

    public init?(_ style: ElementStyle) {
        guard style.stroke != .null || style.dash != .null || !style.lineCap.isEmpty || !style.lineJoin.isEmpty else { return nil }
        trim = StrokeTrim(style.stroke)
        dash = LoomStrokeDash(style.dash)
        cap = style.lineCap
        join = style.lineJoin
    }
}
