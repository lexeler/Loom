import CLoomHost
import Foundation
import LoomCore

enum KeyboardFocus {
    static func stops(at e: Element) -> Bool {
        !e.style.disabled && (Field.takes(e) || e.kind == .timePicker || e.isInteractive)
    }

    static func presses(_ e: Element) -> Bool {
        ![.slider, .stepSlider, .segments, .chart, .chartPreview, .chartLegend, .pieChart].contains(e.kind) && !(e.kind == .button && e.style.disabled)
    }
}

extension Screen {
    func tabStops(keeping current: Element?) -> [Element] {
        LoomFocusTraversal.order(in: runtime, keeping: current, isInteractive: KeyboardFocus.stops).filter { $0 === current || KeyboardFocus.stops(at: $0) }
    }

    var focusRing: (frame: CGRect, radius: CGFloat)? {
        focused.flatMap { LoomFocusTraversal.ring(around: $0, in: runtime) { self.stableWindow($0).bounds(CGRect(origin: .zero, size: $0.frame.size)) } }
    }

    func operate(_ name: String) -> Bool {
        guard let e = focused else { return nestedScreens.contains { $0.operate(name) } }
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
            step(e, by: direction)
        }
        return true
    }
}
