import Foundation

public struct LoomSpokenView: Equatable {
    public var label: String
    public var value: String?
    public var number: Double?
    public var isOn: Bool?
    public var help: String
    public var state: LoomSpokenContent.State?
    public var isContent = false

    public var labelWithValue: String { [label, value ?? ""].filter { !$0.isEmpty }.joined(separator: ", ") }
}

public extension LoomAccessibilityReader {
    func spoken(_ e: Element, role: LoomAccessibilityRole, parsed: NSString? = nil) -> LoomSpokenView {
        let style = e.style, explicit = givenValue(of: e), given = explicit == .null ? nil : explicit.text
        var view = LoomSpokenView(label: style.accessibilityLabel, help: style.accessibilityHelp)
        func name(_ text: @autoclosure () -> String) { if view.label.isEmpty { view.label = text() } }
        switch e.kind {
        case .text where style.accessibilityRole == "staticTextValue":
            view.value = given ?? text(of: e)
        case .text:
            name(text(of: e, parsed: parsed))
            if explicit != .null, role.holdsState { view.isOn = explicit.isTruthy } else { view.value = given }
        case .toggle:
            name(e.children.first.map { $0.style.accessibilityRole == "sensitive" && !readsSensitive ? "" : text(of: $0) } ?? "")
            (view.isOn, view.value) = (shownChoice(e), explicit.asString)
        case .image where !style.checkmark.isEmpty:
            (view.isOn, view.value) = (style.value != 0, explicit.asString)
        case .slider, .progress:
            (view.number, view.value) = (style.value, given)
        case .stepSlider:
            let options = LoomStepOption.read(style.steps), index = shownStep(e, count: options.count)
            name([options.first, options.last].compactMap { $0?.label }.joined(separator: " \u{2013} "))
            view.value = given ?? (options.indices.contains(index) ? options[index].label : nil)
        case .textField, .searchField, .tokenField:
            name(style.placeholder)
            view.value = fieldValue(e)
        case .segments:
            let titles = LoomSegmentOption.read(style.steps).map(\.title)
            view.value = LoomSegmentSelection.index(of: style.value, count: titles.count, overlapping: style.overlapping).map { titles[$0] }
        case .chart, .chartPreview, .chartLegend:
            let chart = shownChart(e)
            name(chart.label)
            view.value = given ?? chart.value
        default:
            readContent(of: e, role: role, into: &view)
        }
        return view
    }

    private func givenValue(of e: Element) -> Value { e.style.accessibilityValue.asString == "" ? .null : e.style.accessibilityValue }

    private func readContent(of e: Element, role: LoomAccessibilityRole, into view: inout LoomSpokenView) {
        let explicit = givenValue(of: e), isNamed = LoomAccessibilityRole(named: e.style.accessibilityRole) != nil
        let content = readsParts(of: e) ? LoomSpokenContent(of: e, readsSensitive: readsSensitive) { text(of: $0) } : LoomSpokenContent()
        var (label, details) = content.named(view.label)
        view.isContent = true
        while let last = details.last, last.allSatisfy(LoomSpokenContent.isChevron) { details.removeLast() }
        if !isNamed { view.state = content.state?.kind }
        if role.holdsState || view.state != nil {
            view.isOn = content.isOn(explicit)
            view.value = explicit.asString ?? details.joined(separator: ", ")
        } else {
            view.value = explicit == .null ? details.joined(separator: ", ") : explicit.text
        }
        label = LoomSpokenContent.trimmed(label)
        view.label = label
        view.value = view.value.map(LoomSpokenContent.trimmed).flatMap { $0.isEmpty ? nil : $0 }
        if view.help.isEmpty { view.help = content.help }
    }
}
