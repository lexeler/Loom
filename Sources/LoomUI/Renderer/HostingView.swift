import Foundation
import LoomCore
#if LOOM_PORTABLE
@_spi(LoomDesktop) import LoomUI

extension Screen {
    var allowsPressScaling: Bool { LoomView.allowsPressScaling }
    var ignoresPointer: Bool { hostingView.map { $0.window == nil || sequence(first: $0 as LoomHostView, next: \.superview).contains { !$0.userInteractionEnabled } } == true }
    func beforePress(_ p: CGPoint) -> CGPoint { hostingView?.placeBeforePress(p) ?? p }
    var hostRow: Element? { hostingView?.accessibilityRow }
    func hostRaises(_ e: Element) -> Bool { hostingView?.raises(e) != false }
    func hostTakesRaised(_ p: CGPoint, over scroll: ObjectIdentifier) -> Bool { hostingView?.takesRaisedPress(at: p, over: scroll) == true }
    var hostLeavesOut: (Element) -> Bool { hostingView?.leavesOutAccessibilityRow() ?? { _ in false } }
    func hostFocuses(_ e: Element) { hostingView?.focusHostedControl(e) }
    func hostShows(_ e: Element) -> Bool { hostingView?.prepareAccessibilityRowAction(e) != false }
    func hostKeepsFocus(at p: CGPoint) -> Bool { hostingView?.preservesPointerFocus?(p) == true }
    private static let fieldCommands: [String: LoomFieldCommand] = ["escape": .cancel, "backspace": .deleteBackward, "enter": .submit]
    func hostTakes(_ name: String) -> Bool { Self.fieldCommands[name].map { hostingView?.onHostFieldCommand?($0) == true } ?? false }
    func checksWindowPointer(_ e: Element) -> Bool { hostingView?.checksWindowPointer(e) == true }
    func pressedHit(_ e: Element, at p: CGPoint) -> CGPoint? { hostingView.map { $0.pressedHit(e, at: p) } ?? hit(p, { $0 === e })?.local }
    func passSecondary() { LoomPortableInput.shared.currentEvent.map { hostingView?.nextResponder?.rightMouseDown(with: $0) } }
    func windowPointerHit(_ e: Element, at p: CGPoint) -> CGPoint? {
        hostingView.flatMap { $0.windowPointerHit(e, in: $0.window, at: $0.convert(p, to: nil))?.local }
    }
    func pressOutsideGlass(_ e: Element, at p: CGPoint) { hostingView?.pressOutsideGlass(e, at: p) }
    func dragOutsideGlass(to p: CGPoint) { if painter.toggleDrag == nil { hostingView?.dragOutsideGlass(to: p) } }
    func releaseOutsideGlass() { hostingView?.releaseOutsideGlass() }
}
#else
extension Screen {
    var allowsPressScaling: Bool { true }
    var ignoresPointer: Bool { false }
    var pressedHost: PressedHost? { nil }
    func beforePress(_ p: CGPoint) -> CGPoint { p }
    var hostRow: Element? { nil }
    func hostRaises(_ e: Element) -> Bool { true }
    func hostTakesRaised(_ p: CGPoint, over scroll: ObjectIdentifier) -> Bool { false }
    var hostLeavesOut: (Element) -> Bool { { _ in false } }
    func hostFocuses(_ e: Element) {}
    func hostShows(_ e: Element) -> Bool { true }
    func hostKeepsFocus(at p: CGPoint) -> Bool { false }
    func hostTakes(_ name: String) -> Bool { false }
    func checksWindowPointer(_ e: Element) -> Bool { false }
    func pressedHit(_ e: Element, at p: CGPoint) -> CGPoint? { hit(p, { $0 === e })?.local }
    func passSecondary() {}
    func windowPointerHit(_ e: Element, at p: CGPoint) -> CGPoint? { nil }
    func pressOutsideGlass(_ e: Element, at p: CGPoint) {}
    func dragOutsideGlass(to p: CGPoint) {}
    func releaseOutsideGlass() {}
}
#endif
