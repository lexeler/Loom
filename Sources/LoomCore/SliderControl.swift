import Foundation

public struct LoomVerticalSlider: Equatable {
    public let content: CGRect
    public let top: CGFloat
    public let length: CGFloat

    public init(size: CGSize, padding: Insets) {
        content = CGRect(x: padding.leading, y: padding.top, width: max(0, size.width - padding.horizontal), height: max(0, size.height - padding.vertical))
        top = content.minY + content.width / 2
        length = max(0, content.height - content.width)
    }

    public init?(_ element: Element, size: CGSize? = nil) {
        guard element.kind == .slider, element.style.vertical else { return nil }
        self.init(size: size ?? element.frame.size, padding: element.style.padding)
    }

    public func knob(at fraction: CGFloat, scale: CGFloat) -> CGRect {
        let side = content.width, device = max(1, scale)
        return CGRect(x: LoomLinearGeometry.floor(content.midX - side / 2, scale), y: ((top - side / 2 + (1 - fraction) * length) * device).rounded() / device, width: side, height: side)
    }

    public func nudged(_ fraction: Double, by points: CGFloat) -> Double? {
        length > 0 && points != 0 ? max(0, min(1, fraction + Double(points / length))) : nil
    }

    public func clicked(at y: CGFloat, step: Double?, span: Double) -> Double? {
        guard length > 0 else { return nil }
        var fromTop = Double((y - top) / length)
        if let step, step > 0, span > 0 {
            let unit = step / span
            fromTop = (fromTop / unit).rounded() * unit
        }
        return max(0, min(1, 1 - fromTop))
    }

    public func fraction(atY y: CGFloat, fallbackHeight: CGFloat) -> CGFloat {
        length > 0 ? (top + length - y) / length : 1 - y / max(1, fallbackHeight)
    }
}

public enum LoomSliderStep {
    public static func increment(for style: ElementStyle) -> Double {
        style.step.flatMap { $0 > 0 ? $0 : nil } ?? (style.maxValue - style.minValue) / 20
    }

    public static func value(from current: Double, by direction: Int, style: ElementStyle) -> Double? {
        value(to: current + Double(direction) * increment(for: style), from: current, style: style, relative: true)
    }

    public static func value(to target: Double, from current: Double, style: ElementStyle, relative: Bool = false) -> Double? {
        guard target.isFinite else { return nil }
        var next = max(style.minValue, min(style.maxValue, target))
        if next > style.minValue, next < style.maxValue, let step = style.step, step > 0 {
            let snapped = style.minValue + ((next - style.minValue) / step).rounded() * step
            let tolerance = min(step, style.maxValue - style.minValue) * 1e-9
            if style.maxValue - next <= tolerance {
                next = style.maxValue
            } else if !relative || abs(snapped - next) <= tolerance {
                next = min(style.maxValue, snapped)
            }
        }
        return next == current ? nil : next
    }

    public static func isResetClick(clicks: Int, style: ElementStyle) -> Bool {
        clicks == 2 && !style.disabled && style.knob != nil && style.lineWidth == nil && !style.vertical
    }

    public static func resetValue(for style: ElementStyle) -> Double {
        style.origin ?? style.minValue
    }
}

public enum LoomSeekBar {
    public enum Phase: String, Equatable {
        case start
        case move
        case hover
        case end
    }

    public enum DragStep: Equatable {
        case none
        case seekLive(Double)
        case seekPreview(fraction: Double, value: Double)
        case knob(Double)
        case step(Double)
    }

    public enum ReleaseStep: Equatable {
        case none
        case knob
        case track(emitsTrailingMove: Bool)
        case vertical
    }

    public static func takes(_ e: Element) -> Bool { e.kind == .slider && !e.style.vertical && e.style.lineWidth != nil }

    public static func isLinear(_ e: Element) -> Bool { takes(e) && e.style.linear != .null }

    public static func hasKnob(_ e: Element) -> Bool { e.kind == .slider && !e.style.vertical && e.style.lineWidth == nil && e.style.knob != nil }

    public static func usesControlWidth(_ e: Element) -> Bool { isLinear(e) && LoomLinearOptions(e.style.linear).scrubUsesControlWidth }

    public static func isLive(_ e: Element) -> Bool { LoomLinearOptions(e.style.linear).live }

    public static func geometry(_ e: Element) -> LoomLinearGeometry {
        var geometry = LoomLinearGeometry()
        geometry.options = LoomLinearOptions(e.style.linear)
        geometry.height = max(0, e.style.lineWidth ?? 0)
        geometry.insets = e.style.padding
        return geometry
    }

    public static func value(for style: ElementStyle, fraction: Double) -> Double {
        style.minValue + fraction * (style.maxValue - style.minValue)
    }

    public static func scrubValue(_ e: Element, atX x: CGFloat, width: CGFloat, trackFraction: Double) -> Double {
        let fraction: Double
        if usesControlWidth(e) {
            fraction = width > 0 ? Double(max(0, min(1, x / width))) : 0
        } else {
            fraction = trackFraction
        }
        return value(for: e.style, fraction: fraction)
    }

    public static func dragStep(for e: Element, fraction: Double, preview: Double) -> DragStep {
        guard !e.style.disabled else { return .none }
        let target = value(for: e.style, fraction: fraction)
        if takes(e) {
            return isLive(e) ? .seekLive(target) : .seekPreview(fraction: fraction, value: preview)
        }
        if hasKnob(e) { return .knob(target) }
        return .step(target)
    }

    public static func releaseStep(for e: Element) -> ReleaseStep {
        if hasKnob(e) { return .knob }
        if takes(e) { return .track(emitsTrailingMove: isLinear(e)) }
        if e.kind == .slider, e.style.vertical { return .vertical }
        return .none
    }
}

public struct LoomScrubState {
    public struct Active {
        public private(set) weak var element: Element?
        public let action: Int32
        public let rowKey: Value?
    }

    public struct Hover {
        public private(set) weak var element: Element?
        public let value: Double
    }

    public struct HoverEvent {
        public let element: Element
        public let action: Int32
        public let value: Double?
    }

    public enum Finish {
        case none
        case endOnly(Element, Int32)
        case finish
    }

    public private(set) var active: Active?
    public private(set) var hover: Hover?

    public init() {}

    public var hasHover: Bool { hover != nil }

    public mutating func start(_ element: Element, rowKey: Value? = nil) -> Int32? {
        guard let action = element.style.onScrub, !element.style.disabled else { return nil }
        active = Active(element: element, action: action, rowKey: rowKey)
        return action
    }

    public mutating func clearActive() { active = nil }

    public mutating func cancel() -> (element: Element, action: Int32)? {
        defer { active = nil }
        guard let started = active, let element = started.element, !element.style.disabled, element.style.onScrub == started.action else { return nil }
        return (element, started.action)
    }

    public mutating func finish(element: Element?, isBusy: (Element) -> Bool, isAttached: (Element) -> Bool, sameRow: (Element, Value?) -> Bool = { _, _ in true }) -> Finish {
        let started = active
        active = nil
        if let started, let target = started.element, target.style.disabled || isBusy(target) {
            if hover?.element === target { hover = nil }
            guard target.style.onScrub == started.action, isAttached(target), sameRow(target, started.rowKey) else { return .none }
            return .endOnly(target, started.action)
        }
        guard let element, !element.style.disabled, !isBusy(element), isAttached(element) else { return .none }
        return .finish
    }

    public mutating func moveHover(to element: Element?, value: Double?) -> [HoverEvent] {
        var events: [HoverEvent] = []
        if let old = hover, old.element !== element {
            hover = nil
            if let target = old.element, let action = target.style.onScrub {
                events.append(HoverEvent(element: target, action: action, value: nil))
            }
        }
        guard let element, let value, !element.style.disabled, let action = element.style.onScrub else { return events }
        if hover?.element === element, hover?.value == value { return events }
        hover = Hover(element: element, value: value)
        events.append(HoverEvent(element: element, action: action, value: value))
        return events
    }

    public mutating func updateHoverValue(on element: Element, to value: Double) -> HoverEvent? {
        guard let current = hover, current.element === element, current.value != value,
              !element.style.disabled, let action = element.style.onScrub else { return nil }
        hover = Hover(element: element, value: value)
        return HoverEvent(element: element, action: action, value: value)
    }
}
