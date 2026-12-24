import CLoomHost
import Foundation
import LoomCore
import LoomNavigation

enum KeyboardFocus {
    struct Ring {
        let frame: CGRect
        let radius: Double
    }

    struct Place {
        let selection: Range<Int>?
        let timeField: Int?
    }

    static func stops(at e: Element) -> Bool {
        let s = e.style
        guard !s.disabled else { return false }
        if Field.takes(e) || e.kind == .timePicker { return true }
        switch e.kind {
        case .colorPicker: return false
        case .button, .toggle, .slider, .stepSlider, .segments, .chart, .chartPreview, .chartLegend, .pieChart: return Screen.interactive(e)
        default: return s.onTap != nil || s.onLongPress != nil
        }
    }

    static func presses(_ e: Element) -> Bool {
        ![.slider, .stepSlider, .segments, .chart, .chartPreview, .chartLegend, .pieChart].contains(e.kind) && !(e.kind == .button && e.style.disabled)
    }
}

extension Desktop {
    static func rememberFocus(of document: Screen) {
        window.focus.forget(document)
        document.places = [:]
        guard let (screen, e) = document.focusHolder else { return }
        window.focus.remember(e, for: document)
        document.places = [ObjectIdentifier(e): KeyboardFocus.Place(selection: screen.painter.field?.edit.selection, timeField: screen.painter.timeEntry?.index)]
    }

    static func restoreFocus(of document: Screen) {
        let places = document.places
        document.places = [:]
        var holder: Screen?
        let e = window.focus.take(for: document) { e in
            holder = document.owner(of: e)
            return holder.map { !e.style.disabled && LoomFocusTraversal.isVisible(e, in: $0.runtime, forTab: false) } == true
        }
        guard let e, let holder, document.focusHolder == nil, !document.isWaitingForFocus else { return }
        holder.returnFocus(to: e, places[ObjectIdentifier(e)])
    }
}

extension Screen {
    var focusHolder: (screen: Screen, element: Element)? {
        if let e = painter.field?.element ?? painter.timeEntry?.element ?? focused { return (self, e) }
        return nested.values.lazy.compactMap(\.focusHolder).first
    }

    fileprivate func owner(of e: Element) -> Screen? {
        guard sequence(first: e, next: \.parent).contains(where: { $0 === runtime.root }) else { return nested.values.lazy.compactMap { $0.owner(of: e) }.first }
        return self
    }

    private func moveSegment(_ e: Element, right: Bool) {
        let count = LoomSegmentOption.read(e.style.steps).count
        guard !isBusy(e), let next = LoomSegmentSelection.neighbor(of: LoomSegmentSelection.exactIndex(of: currentValue(e.style), count: count), count: count, forward: right != e.rightToLeft) else { return }
        if painter.scrollsTitles(e) { painter.strip(e).reveal(next) }
        pick(e, next)
    }

    func tabStops(keeping current: Element?) -> [Element] {
        LoomFocusTraversal.order(in: runtime, keeping: current, isInteractive: KeyboardFocus.stops).filter { $0 === current || KeyboardFocus.stops(at: $0) }
    }

    var focusRing: KeyboardFocus.Ring? {
        guard let e = focused else { return nil }
        let frame = window(e).bounds(CGRect(origin: .zero, size: e.frame.size))
        var ring = frame.insetBy(dx: -3, dy: -3), parent = e.parent
        let radius = max(4, min(Double(e.style.cornerRadius) + 3, Double(ring.height) / 2))
        while let x = parent {
            if x.kind.isScroll {
                let port = window(x).bounds(CGRect(origin: .zero, size: x.frame.size))
                guard port.intersects(frame) else { return nil }
                ring = ring.intersection(port.insetBy(dx: -3, dy: -3))
            }
            parent = x.parent
        }
        return KeyboardFocus.Ring(frame: ring, radius: radius)
    }

    func operate(_ name: String) -> Bool {
        guard let e = focused else { return nestedScreens.contains { $0.operate(name) } }
        if e.kind == .segments, name == "left" || name == "right" {
            hideTooltips()
            loom_host_redraw()
            moveSegment(e, right: name == "right")
            return true
        }
        guard let action = LoomFocusedControlKey.action(for: name, on: e) else { return false }
        hideTooltips()
        loom_host_redraw()
        switch action {
        case .clear:
            unfocus()
        case _ where isBusy(e):
            return true
        case .activate:
            guard KeyboardFocus.presses(e) else { return true }
            let center = CGPoint(x: e.frame.width / 2, y: e.frame.height / 2)
            activate(e, center, window(e).apply(center), 0, flipping: e.kind == .toggle ? e : nil)
        case let .adjust(direction):
            guard !e.style.disabled else { return true }
            let style = e.style
            let isStepSlider = e.kind == .stepSlider
            let current = isStepSlider ? Double(shownStep(e)) : currentValue(style)
            let increment = isStepSlider ? 1 : style.step.flatMap { $0 > 0 ? $0 : nil } ?? (style.maxValue - style.minValue) / 20
            step(e, to: current + Double(direction) * increment)
        }
        return true
    }
}
