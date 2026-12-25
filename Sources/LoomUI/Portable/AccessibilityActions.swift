import LoomCore

extension LoomAccessibilityHost {
    func takesAccessibilityAdjust(_ e: Element) -> Bool {
        e.takesAccessibilityActions(interactive: isInteractive(e), trust: trust, link: false, hasAdjustables: runtime.hasAdjustables).adjust
    }

    func takesAccessibilityPress(_ e: Element) -> Bool {
        e.takesAccessibilityActions(interactive: isInteractive(e), trust: trust, link: singleLink(e) != nil, hasAdjustables: runtime.hasAdjustables).press
    }

    func localizedAction(_ key: String, _ fallback: String) -> String {
        let text = runtime.environment?.localized(key) ?? key
        return text == key ? fallback : text
    }

    func chartSteps(for e: Element) -> [(name: String, step: ChartAccessibility.Step)] {
        guard !e.style.disabled else { return [] }
        switch e.kind {
        case .chartPreview:
            var zoomed = false
            if case let .chartPreview(_, shown) = shownControl(e) { zoomed = shown }
            return ChartAccessibility.previewSteps(zoomed: zoomed) { runtime.environment?.localized($0) }
        case .chartLegend:
            guard case let .chartLegend(series, _) = shownControl(e) else { return [] }
            return ChartAccessibility.seriesSteps(series)
        default:
            return []
        }
    }
}
