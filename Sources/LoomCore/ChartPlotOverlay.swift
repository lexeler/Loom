import Foundation
import LoomGeometry

public struct ChartPlotViewport: Equatable {
    public let range: ClosedRange<Double>
    public let left: ClosedRange<Double>
    public let right: ClosedRange<Double>?
    public let leftTicks: [ChartYTick]
    public let rightTicks: [ChartYTick]

    public func yRange(forSeries index: Int, dualAxis: Bool) -> ClosedRange<Double> {
        dualAxis && index == 1 ? (right ?? left) : left
    }
}

public struct ChartPlotOverlay: Equatable {
    public struct Bullet: Equatable {
        public let seriesIndex: Int
        public let frame: CGRect
    }

    public static let bulletDiameter: CGFloat = 8

    public let hoveredIndex: Int
    public let x: CGFloat
    public let crosshairFrame: CGRect?
    public let bullets: [Bullet]

    public static func showsCrosshair(for type: ChartType) -> Bool {
        !type.isBar && type != .pie
    }

    public static func showsBullets(for type: ChartType) -> Bool {
        type == .line || type == .area || type == .step
    }

    public init?(
        data: ChartData,
        type: ChartType,
        dualAxis: Bool,
        visibleMask: [Bool],
        hoveredIndex: Int?,
        plotRect: CGRect,
        viewport: ChartPlotViewport
    ) {
        guard type != .pie, let index = hoveredIndex, index >= 0, index < data.count else { return nil }
        let plotXMin = data.plotXMin(for: type)
        let span = max(1e-9, data.xMax - plotXMin)
        let visLo = plotXMin + viewport.range.lowerBound * span
        let visHi = plotXMin + viewport.range.upperBound * span
        let visSpan = max(1e-9, visHi - visLo)
        let end = data.x[index]
        var xValue = end
        if type == .step {
            let start = index == 0 ? plotXMin : data.x[index - 1]
            guard start <= visHi else { return nil }
            if end < visLo {
                guard !dualAxis, index + 1 < data.count, visLo - end <= data.x[index + 1] - visLo else { return nil }
            }
            let anchor = dualAxis ? start + (end - start) * 0.5 : end
            xValue = min(visHi, max(visLo, anchor))
        }
        let px = CGFloat((xValue - visLo) / visSpan) * plotRect.width
        let lineX = type == .step ? min(floor(px), max(0, plotRect.width - 1)) : floor(px)

        self.hoveredIndex = index
        self.x = px
        self.crosshairFrame = Self.showsCrosshair(for: type) ? CGRect(x: lineX, y: 0, width: 1, height: plotRect.height) : nil

        if Self.showsBullets(for: type) {
            let radius = Self.bulletDiameter * 0.5
            var bullets: [Bullet] = []
            bullets.reserveCapacity(data.series.count)
            for (seriesIndex, series) in data.series.enumerated() {
                let visible = seriesIndex < visibleMask.count ? visibleMask[seriesIndex] : true
                guard visible, index < series.values.count else { continue }
                let yRange = viewport.yRange(forSeries: seriesIndex, dualAxis: dualAxis)
                let denom = max(1e-9, yRange.upperBound - yRange.lowerBound)
                let py = plotRect.height - CGFloat((series.values[index] - yRange.lowerBound) / denom) * plotRect.height
                bullets.append(Bullet(
                    seriesIndex: seriesIndex,
                    frame: CGRect(x: px - radius, y: py - radius, width: Self.bulletDiameter, height: Self.bulletDiameter)
                ))
            }
            self.bullets = bullets
        } else {
            self.bullets = []
        }
    }
}
