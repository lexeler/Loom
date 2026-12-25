import Foundation
import LoomCore

struct LoomAccessibilityGroupContext: Equatable {
    let voiceOver: Bool
    let segmentParent: ObjectIdentifier?
}

extension LoomView: LoomAccessibilityHost {
    func hasNativeView(_ e: Element) -> Bool { nativeView(for: e) != nil }

    func hasOwnParts(_ e: Element) -> Bool {
        switch e.kind {
        case .segments: return e.style.overlapping && e.renderObject is SegmentsLayer
        case .timePicker: return e.renderObject is TimePickerLayer
        case .keyEntry: return e.renderObject is KeyEntryLayer
        case .codeField: return e.renderObject is CodeFieldLayer
        case .tokenField: return natives[ObjectIdentifier(e)] is LoomTokenFieldControl
        case .searchField: return natives[ObjectIdentifier(e)] is LoomSearchFieldControl
        default: return false
        }
    }

    func offersTextActions(_ e: Element) -> Bool { textBox(e)?.actions.isEmpty == false && textActionHandler(e) != nil }

    func styledText(_ e: Element) -> LoomAccessibilityText? {
        if let box = e.textLayout as? TextBox, box.key.host != nil { return (box.string, box.links) }
        guard TextSystem.hasMarkup(e) else { return nil }
        let markup = TextSystem.markup(e)
        return (markup.string as NSString, markup.links)
    }

    func secretText(_ e: Element) -> String? { textSystem.secretText(for: e.style.secretText, format: e.style.secretFormat) }

    func shownControl(_ e: Element) -> LoomShownControl? {
        switch e.renderObject {
        case let layer as StepSliderLayer: return .step(layer.current)
        case let layer as ChartLayer: return .chart(layer.effectiveType, seriesCount: layer.data.series.count)
        case let layer as ChartPreviewLayer: return .chartPreview(layer.range, zoomed: layer.isPieZoomed)
        case let layer as ChartLegendLayer: return .chartLegend(layer.series, visible: layer.visibleMask)
        default: return nil
        }
    }
}

extension LoomView {
    func adjust(_ e: Element?, up: Bool) -> Bool {
        guard let e, isAdjustable(e), !e.style.hidden, let action = e.style.onAccessibilityAdjust else { return false }
        runtime.perform(action: action, on: e, arguments: [.bool(up)])
        updateNow()
        return true
    }

    func step(_ e: Element?, up: Bool) -> Bool {
        if let e, e.kind == .stepSlider { return stepSlider(e, by: up ? 1 : -1) }
        guard let e = e, e.takesSliderSteps, !isBusy(e) else { return false }
        if let next = LoomSliderStep.value(from: e.style.value, by: up ? 1 : -1, style: e.style) { setSlider(e, next) }
        updateNow()
        return true
    }

    func customActions(for e: Element) -> [LoomAccessibilityAction] {
        let actions = moveActions(for: e) + swipeActions(for: e) + sliderActions(for: e) + segmentActions(for: e) + chartActions(for: e) + namedActions(for: e)
        guard runtime.hasBusy else { return actions }
        return actions.map { action in
            LoomAccessibilityAction(name: action.name) { [weak e] in e?.isInBusySubtree != true && action.handler() }
        }
    }

    func sliderActions(for e: Element) -> [LoomAccessibilityAction] {
        guard e.takesSliderSteps, e.style.step != nil else { return [] }
        return [
            LoomAccessibilityAction(name: localizedAction("VoiceOver.Common.Up", "Up")) { [weak self, weak e] in self?.step(e, up: true) ?? false },
            LoomAccessibilityAction(name: localizedAction("VoiceOver.Common.Down", "Down")) { [weak self, weak e] in self?.step(e, up: false) ?? false },
        ]
    }

    func segmentActions(for e: Element) -> [LoomAccessibilityAction] {
        guard e.kind == .segments, !e.style.disabled else { return [] }
        let options = LoomSegmentOption.read(e.style.steps)
        return (e.style.steps.asList ?? []).enumerated().map { index, title in
            LoomAccessibilityAction(name: options[index].title) { [weak self, weak e] in
                guard let self, let e, !e.style.disabled, !e.style.hidden,
                      let titles = e.style.steps.asList, titles.indices.contains(index), titles[index] == title else { return false }
                self.pickSegment(e, index, changed: index != LoomSegmentSelection.index(of: e.style.value, count: options.count, overlapping: e.style.overlapping))
                return true
            }
        }
    }

    func chartActions(for e: Element) -> [LoomAccessibilityAction] {
        chartSteps(for: e).map { name, step in
            LoomAccessibilityAction(name: name) { [weak self, weak e] in
                guard let self, let e else { return false }
                return self.performChartStep(step, on: e)
            }
        }
    }

    private func performChartStep(_ step: LoomChartStep, on e: Element) -> Bool {
        switch step {
        case let .page(offset):
            guard let next = (e.renderObject as? ChartPreviewLayer)?.selectAdjacentPage(offset) else { return false }
            applyChartRange(e, next)
        case let .period(period):
            guard let layer = e.renderObject as? ChartPreviewLayer else { return false }
            let next = period.range(from: layer.range, minRange: layer.options.minRange)
            layer.setInteractiveRange(next)
            applyChartRange(e, next)
        case let .series(index):
            guard let ids = (e.renderObject as? ChartLegendLayer)?.toggle(index: index) else { return false }
            applyChartVisible(e, ids)
        }
        return true
    }

    func swipeActions(for e: Element) -> [LoomAccessibilityAction] {
        guard let (row, options) = LoomSwipeAction.offered(to: e) else { return [] }
        return options.map { option in
            LoomAccessibilityAction(name: option.title) { [weak self, weak row] in
                guard let self, let row, self.isAttached(row), let action = LoomSwipeAction.action(for: option.id, of: row) else { return false }
                self.runtime.perform(action: action, on: row, arguments: [.string(option.id)])
                return true
            }
        }
    }

    func namedActions(for e: Element) -> [LoomAccessibilityAction] {
        LoomNamedAction.offered(by: e).map { named in
            LoomAccessibilityAction(name: named.name) { [weak self, weak e] in
                guard let self, let e, named.isOffered(by: e) else { return false }
                if self.wantsAccessibilityRowProxy(e), !self.isMountedAccessibilityRowProxy(e) { return false }
                self.runtime.perform(action: named.action, on: e, arguments: [.int(named.index)])
                return true
            }
        }
    }
}
