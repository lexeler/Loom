#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomViewInput: LoomFocusObserver {
    public private(set) weak var view: LoomView?
    public private(set) weak var element: Element?

    init(_ element: Element, in view: LoomView) { (self.element, self.view) = (element, view) }

    public func focusChanged(_ focused: Bool) {
        guard focused, let view, let element else { return }
        _ = view.surface.focusInput(element)
    }
}

extension LoomView: LoomFocusObserver {
    public func focusChanged(_ focused: Bool) { onKeyboardFocus?(focused) }
}

extension LoomView: LoomHitRoutingHost {
    var ownHit: LoomHostView { self }
    var isHosted: Bool { superview != nil }
}

public extension LoomView {
    func update(theme context: LoomUIContext) { theme = context.theme }

    func replaceTheme(_ next: LoomTheme) {
        theme = next
        updateIfPending()
    }

    func startSources() { runtime.activateSources() }

    func layoutSubtreeIfNeeded() {
        updateIfPending()
        for case let view as LoomView in subviews { view.layoutSubtreeIfNeeded() }
    }

    func absoluteFrame(_ element: Element) -> CGRect { rect(of: element) }

    func renderedFrame(_ element: Element) -> CGRect { RenderedInspection.frame(element) { _ in nil } }

    func elements(where match: (Element) -> Bool, limit: Int = 256) -> [Element] {
        RenderedInspection.elements(in: runtime.root, limit: limit, where: match)
    }

    func deepestElement(at point: CGPoint, where match: (Element) -> Bool) -> Element? { hosted.hit(point, where: match)?.element }

    func interactiveElement(at point: CGPoint) -> Element? { deepestElement(at: point) { $0.isInteractive(nativeKinds: context.nativeControls) } }

    func hasControl(at point: CGPoint) -> Bool {
        guard !isHidden, bounds.contains(point) else { return false }
        if interactiveElement(at: point) != nil { return true }
        guard let hit = hitTest(CGPoint(x: point.x + frame.minX, y: point.y + frame.minY)) else { return false }
        return hit !== self
    }

    func hideFromAccessibility() { isAccessibilityHidden = true }

    func scrollWheel(with event: LoomInputEvent) { _ = surface.scroll(event, at: convert(event.locationInWindow, from: nil)) }

    func snapshotImage(scale: CGFloat) -> LoomPixelImage? {
        updateIfPending()
        return surface.snapshot(scale: scale)
    }

    @_spi(LoomTools) func automationVisible(_ element: Element) -> Bool {
        LoomElementReach(element, in: bounds) { self.renderedFrame($0) }.isVisible
    }

    func interactionView(id: String) -> LoomHostView? {
        updateIfPending()
        interactionViews = interactionViews.filter { $0.value.superview === self }
        guard let element = element(id: id) else { return nil }
        let view = interactionViews[id] ?? LoomHostView(frame: .zero)
        view.isEventLess = true
        view.frame = renderedFrame(element)
        if view.superview == nil { addSubview(view) }
        interactionViews[id] = view
        return view
    }

    internal func takesPointer(_ event: LoomInputEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        switch event.eventKind {
        case .primaryDown, .primaryDragged, .primaryUp: return onHostPrimaryPointer?(event, point) == true
        case .secondaryDown, .secondaryUp: return onHostSecondaryPointer?(event, point) == true
        case .scroll: return onHostScrollWheel?(event) == true
        default: return false
        }
    }

    func showInputCaptureHint() { surface.showInputCaptureHint() }

    func releasePointerLock() { surface.releasePointerLock() }

    @discardableResult
    func focusField(id: String) -> Bool {
        updateIfPending()
        guard let window, let input = element(id: id).flatMap(LoomInputLookup.input), !input.style.disabled else { return false }
        return window.makeFirstResponder(LoomViewInput(input, in: self))
    }

    func firstTextInputResponder() -> LoomFocusTarget? {
        LoomInputLookup.first(in: runtime.root) { LoomViewInput($0, in: self) }
    }

    func passEvent() { eventPassed = true }

    @discardableResult
    func handleTaking(_ name: String, _ arguments: [Value] = [], directInput: Bool = false) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == name }) else { return false }
        let outer = eventPassed
        eventPassed = false
        let taken = handle(name, arguments, directInput: directInput) && !eventPassed
        eventPassed = outer
        return taken
    }
}
#endif
