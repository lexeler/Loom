import Foundation

public struct RadialProgressSegment {
    public var from: LoomPoint
    public var to: LoomPoint

    @inlinable public init(from: LoomPoint, to: LoomPoint) {
        self.from = from
        self.to = to
    }

    @inlinable public func interpolated(to other: RadialProgressSegment, _ t: CGFloat) -> RadialProgressSegment {
        return RadialProgressSegment(from: LoomPoint(x: self.from.x + (other.from.x - self.from.x) * t, y: self.from.y + (other.from.y - self.from.y) * t), to: LoomPoint(x: self.to.x + (other.to.x - self.to.x) * t, y: self.to.y + (other.to.y - self.to.y) * t))
    }

    @inlinable public var length: CGFloat {
        return hypot(self.to.x - self.from.x, self.to.y - self.from.y)
    }
}

public struct RadialProgressGlyphGeometry {
    public let stem: RadialProgressSegment
    public let first: RadialProgressSegment
    public let second: RadialProgressSegment
    public let lineWidth: CGFloat

    @inlinable public init(stem: RadialProgressSegment, first: RadialProgressSegment, second: RadialProgressSegment, lineWidth: CGFloat) {
        self.stem = stem
        self.first = first
        self.second = second
        self.lineWidth = lineWidth
    }

    @inlinable public static func arrow(diameter: CGFloat) -> RadialProgressGlyphGeometry {
        let factor = diameter / 50.0
        let arrowHeadSize: CGFloat = 15.0 * factor
        let arrowLength: CGFloat = 18.0 * factor
        let arrowHeadOffset: CGFloat = 1.0 * factor
        let tip = LoomPoint(x: diameter / 2.0, y: diameter / 2.0 + arrowLength / 2.0 + arrowHeadOffset)
        return RadialProgressGlyphGeometry(
            stem: RadialProgressSegment(from: LoomPoint(x: diameter / 2.0, y: diameter / 2.0 - arrowLength / 2.0 + arrowHeadOffset), to: LoomPoint(x: diameter / 2.0, y: diameter / 2.0 + arrowLength / 2.0 - 1.0 + arrowHeadOffset)),
            first: RadialProgressSegment(from: LoomPoint(x: diameter / 2.0 - arrowHeadSize / 2.0, y: diameter / 2.0 + arrowLength / 2.0 - arrowHeadSize / 2.0 + arrowHeadOffset), to: tip),
            second: RadialProgressSegment(from: LoomPoint(x: diameter / 2.0 + arrowHeadSize / 2.0, y: diameter / 2.0 + arrowLength / 2.0 - arrowHeadSize / 2.0 + arrowHeadOffset), to: tip),
            lineWidth: diameter < 24.0 ? 1.3 : 2.0)
    }

    public static let ringGap: CGFloat = 1.0

    @inlinable public static func ringPathDiameter(diameter: CGFloat, lineWidth: CGFloat, twist: Bool) -> CGFloat {
        return twist ? diameter - lineWidth - lineWidth * lineWidth : diameter - lineWidth
    }

    @inlinable public static func ringInnerRadius(diameter: CGFloat, lineWidth: CGFloat, twist: Bool) -> CGFloat {
        return ringPathDiameter(diameter: diameter, lineWidth: lineWidth, twist: twist) / 2.0 - lineWidth / 2.0
    }

    @inlinable public static func ringCenter(diameter: CGFloat, scale: CGFloat) -> LoomPoint {
        return LoomPoint(x: diameter / 2.0, y: (diameter / 2.0 * scale).rounded(.down) / scale)
    }

    @inlinable public static func cross(diameter: CGFloat, ringInnerRadius: CGFloat) -> RadialProgressGlyphGeometry {
        let lineWidth: CGFloat = 2.0
        let crossSize: CGFloat = min(diameter < 40 ? 9 : 14.0, max(0, ringInnerRadius - lineWidth / 2.0 - ringGap) * sqrt(2.0))
        let center = LoomPoint(x: diameter / 2.0, y: diameter / 2.0)
        return RadialProgressGlyphGeometry(
            stem: RadialProgressSegment(from: center, to: center),
            first: RadialProgressSegment(from: LoomPoint(x: center.x - crossSize / 2.0, y: center.y - crossSize / 2.0), to: LoomPoint(x: center.x + crossSize / 2.0, y: center.y + crossSize / 2.0)),
            second: RadialProgressSegment(from: LoomPoint(x: center.x + crossSize / 2.0, y: center.y - crossSize / 2.0), to: LoomPoint(x: center.x - crossSize / 2.0, y: center.y + crossSize / 2.0)),
            lineWidth: lineWidth)
    }

    @inlinable public static func morph(diameter: CGFloat, ringInnerRadius: CGFloat, value: CGFloat) -> RadialProgressGlyphGeometry {
        let arrow = RadialProgressGlyphGeometry.arrow(diameter: diameter)
        let cross = RadialProgressGlyphGeometry.cross(diameter: diameter, ringInnerRadius: ringInnerRadius)
        return RadialProgressGlyphGeometry(
            stem: arrow.stem.interpolated(to: cross.stem, value),
            first: arrow.first.interpolated(to: cross.first, value),
            second: arrow.second.interpolated(to: cross.second, value),
            lineWidth: arrow.lineWidth + (cross.lineWidth - arrow.lineWidth) * value)
    }
}

public struct RadialProgressFlowPath {
    public let points: [LoomPoint]
    public let distances: [CGFloat]
    public let stemLength: CGFloat
    public let entryDistance: CGFloat
    public let entryAngle: CGFloat
    public let radius: CGFloat
    public let arrowLineWidth: CGFloat
    public let diameter: CGFloat

    @inlinable public var total: CGFloat { distances[distances.count - 1] }

    @inlinable public var handoffProgress: CGFloat {
        return self.stemLength / (2.0 * CGFloat.pi * self.radius)
    }

    public static func make(diameter: CGFloat, ringCenter: LoomPoint, ringRadius: CGFloat) -> RadialProgressFlowPath {
        let factor = diameter / 50.0
        let center = LoomPoint(x: diameter / 2.0, y: diameter / 2.0)
        let arrow = RadialProgressGlyphGeometry.arrow(diameter: diameter)
        func design(_ x: CGFloat, _ y: CGFloat) -> LoomPoint {
            return LoomPoint(x: center.x + x * factor, y: center.y + y * factor)
        }
        let tip = arrow.first.to
        let curveStart = design(-18.283, 11.771)
        var lastControl = design(-19.755, 9.240)
        var entry = design(-20.299, 7.769)
        let entryAngle = atan2(entry.y - ringCenter.y, entry.x - ringCenter.x)
        let projected = LoomPoint(x: ringCenter.x + cos(entryAngle) * ringRadius, y: ringCenter.y + sin(entryAngle) * ringRadius)
        lastControl = LoomPoint(x: lastControl.x + projected.x - entry.x, y: lastControl.y + projected.y - entry.y)
        entry = projected

        var points: [LoomPoint] = [arrow.stem.from, arrow.stem.to, tip]
        func cubic(_ p0: LoomPoint, _ p1: LoomPoint, _ p2: LoomPoint, _ p3: LoomPoint) {
            let steps = 48
            for step in 1 ... steps {
                let t = CGFloat(step) / CGFloat(steps)
                let u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                points.append(LoomPoint(x: a * p0.x + b * p1.x + c * p2.x + d * p3.x, y: a * p0.y + b * p1.y + c * p2.y + d * p3.y))
            }
        }
        cubic(tip, design(0, 21.719), design(-12.189, 21.021), curveStart)
        cubic(curveStart, design(-19.07, 10.577), lastControl, entry)
        let entryIndex = points.count - 1
        let arcSteps = 180
        for step in 1 ... arcSteps {
            let angle = entryAngle + CGFloat(step) / CGFloat(arcSteps) * 2.0 * CGFloat.pi
            points.append(LoomPoint(x: ringCenter.x + cos(angle) * ringRadius, y: ringCenter.y + sin(angle) * ringRadius))
        }
        var distances: [CGFloat] = [0]
        for index in 1 ..< points.count {
            distances.append(distances[index - 1] + hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y))
        }
        return RadialProgressFlowPath(points: points, distances: distances, stemLength: arrow.stem.length, entryDistance: distances[entryIndex], entryAngle: entryAngle, radius: ringRadius, arrowLineWidth: arrow.lineWidth, diameter: diameter)
    }

    @inlinable public func point(at distance: CGFloat) -> LoomPoint {
        let distance = min(max(0, distance), self.distances[self.distances.count - 1])
        var low = 0
        var high = self.distances.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if self.distances[middle] <= distance {
                low = middle
            } else {
                high = middle
            }
        }
        let span = self.distances[high] - self.distances[low]
        let t = span > 0 ? (distance - self.distances[low]) / span : 0
        let a = self.points[low], b = self.points[high]
        return LoomPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }

    @inlinable public func segment(from start: CGFloat, to end: CGFloat) -> [LoomPoint] {
        var result: [LoomPoint] = [self.point(at: start)]
        for index in self.distances.indices where self.distances[index] > start && self.distances[index] < end {
            result.append(self.points[index])
        }
        result.append(self.point(at: end))
        return result
    }

    @inlinable public func travel(_ value: CGFloat) -> CGFloat {
        return value * self.entryDistance
    }
}
