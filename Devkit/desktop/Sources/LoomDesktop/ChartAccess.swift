import Foundation
import LoomCore

extension ChartAccessibility {
    init(_ e: Element) {
        switch e.kind {
        case .chartPreview: self.init(range: ChartPreview.of(e).state.range)
        case .chartLegend:
            let legend = ChartLegend.of(e).state
            self.init(series: legend.series, visible: legend.visibleMask)
        default:
            let chart = ChartState.of(e)
            self.init(options: chart.options, type: chart.shownType, seriesCount: chart.data.series.count)
        }
    }
}

extension Screen {
    func chartSteps(_ e: Element) -> [(name: String, step: ChartAccessibility.Step)] {
        guard !e.style.disabled else { return [] }
        switch e.kind {
        case .chartPreview: return ChartAccessibility.previewSteps(zoomed: ChartPreview.of(e).state.isPieZoomed) { runtime.environment?.localized($0) }
        case .chartLegend: return ChartAccessibility.seriesSteps(ChartLegend.of(e).state.series)
        default: return []
        }
    }
}
