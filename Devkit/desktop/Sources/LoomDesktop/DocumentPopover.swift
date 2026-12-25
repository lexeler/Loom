#if LOOM_PORTABLE
import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
import LoomLayoutPlans
import LoomNavigation
import LoomRenderer
import LoomUI

final class DocumentPopover: OpenedDocument {
    final class Body: LoomHostView {}

    static let gap: CGFloat = 4
    static let margin: CGFloat = 12
    static let reach: CGFloat = 20
    static let patience = 0.2
    private static let shade: CGFloat = 12
    private static let floating = LoomLayoutPlan(document: LoomPlans.floating, reusesResults: true)
    private static let chrome = Result { try LoomCompiler.compile(source) }
    private static let source = #"""
    meta background = "clear"
    state surface = "clear"
    state radius = 0
    state shadow = 0
    ZStack { Rect().fill(surface).cornerRadius(radius).shadow(color: .black, radius: 4, y: 0, opacity: shadow).fillWidth().fillHeight().accessibility(role: "none").onTap {} }.padding(12).fillWidth().fillHeight()
    """#

    struct Anchor {
        private weak var screen: Screen?
        private weak var element: Element?
        private let id: String

        init(screen: Screen, element: Element) { (self.screen, self.element, id) = (screen, element, element.style.id) }

        private init(screen: Screen, id: String) { (self.screen, self.id) = (screen, id) }

        func moved(from old: Screen, to next: Screen) -> Anchor? {
            guard screen === old else { return self }
            return id.isEmpty ? nil : Anchor(screen: next, id: id)
        }

        mutating func visibleFrame() -> CGRect? {
            guard let screen else { return nil }
            if let element {
                if let frame = screen.popoverAnchorFrame(for: element) { return frame }
                if LoomLazyAnchor.isAttached(element, in: screen.runtime) { return nil }
            }
            guard !id.isEmpty, let replacement = screen.visiblePopoverAnchor(id: id) else { return nil }
            element = replacement.element
            return replacement.frame
        }
    }

    struct Pointer {
        let point: CGPoint?
        let held: Bool
    }

    let body = Body(frame: .zero)
    private let backing: LoomView
    private(set) var frame = CGRect.zero
    private(set) var control: CGRect?
    private(set) var anchor: Anchor?
    private var windowSize: CGSize?
    private var pointer: Pointer?
    private var leftAt: Double?

    init(_ screen: Screen, at control: CGRect?, anchor: Anchor?) throws {
        (self.control, self.anchor, backing) = (control, anchor, try .chrome(Self.chrome.get(), for: screen))
        super.init(screen)
        room.masksToBounds = true
        body.addSubview(backing)
        body.addSubview(room)
    }

    override var hasKeys: Bool { screen.meta("acceptsFocus")?.isTruthy ?? false }
    override var isPopover: Bool { true }
    override var chrome: LoomView? { backing }
    var closesItself: Bool { screen.meta("autoclose")?.isTruthy != false }
    var followsAnchor: Bool { anchor != nil }

    func moveAnchor(from old: Screen, to next: Screen) { anchor = anchor?.moved(from: old, to: next) }

    func present(in window: LoomViewWindow, animated: Bool) {
        place(in: window.root.bounds.size)
        window.root.addSubview(body)
        if animated { body.fade(from: 0, to: 1, Self.glide, completion: nil) }
    }

    override func leave(animated: Bool) {
        body.userInteractionEnabled = false
        guard animated else { return body.removeFromSuperview() }
        body.fade(from: body.shownOpacity, to: 0, Self.glide) { [body] _ in body.removeFromSuperview() }
    }

    static func dropLeaving(in root: LoomHostView) {
        for view in root.subviews where view is Body && !view.userInteractionEnabled { view.removeFromSuperview() }
    }

    override func arrange(in size: CGSize, scale: Double, time: Double) { place(in: size) }

    func hasResized(to size: CGSize) -> Bool { windowSize.map { $0 != size } == true }

    private func place(in size: CGSize) {
        windowSize = windowSize ?? size
        frame = popoverFrame(in: size)
        let radius = min(18, min(frame.width, frame.height) / 2)
        let token = screen.meta("popoverBackground")?.asString.flatMap { ColorRef(string: $0) }, isClear = screen.meta("background")?.asString == "clear"
        let surface = token.map { screen.type.palette.ink($0, "background") } ?? (isClear ? .clear : screen.background)
        body.frame = frame.insetBy(dx: -Self.shade, dy: -Self.shade)
        backing.frame = body.bounds
        (room.frame, room.cornerRadius) = (CGRect(x: Self.shade, y: Self.shade, width: frame.width, height: frame.height), radius)
        document.frame = room.bounds
        for (key, value) in ["surface": Self.hex(surface), "radius": .double(Double(radius)), "shadow": .double(surface.a > 0 ? 0.3 : 0)] { backing.runtime.set(key, value) }
    }

    private func popoverFrame(in size: CGSize) -> CGRect {
        let width = Self.length("width", screen) ?? 300, height = Self.length("height", screen) ?? 300, margin = Self.margin
        let room = CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin)
        if let control {
            let body = Self.floating.evaluate("popover", [
                .double(room.width), .double(room.height), .double(width), .double(height),
                .double(control.minX - margin), .double(control.minY - margin), .double(control.width), .double(control.height),
                .string("below"), .double(Self.gap), .int(0),
            ]).frame("body")
            if body.width >= 2, body.height >= 2 { return body.offsetBy(dx: margin, dy: margin) }
        }
        return ModalContainerLayout.centered(CGSize(width: max(1, min(width, room.width)), height: max(1, min(height, room.height))), in: size)
    }

    func track(_ pointer: Pointer) {
        guard closesItself else { return }
        self.pointer = pointer
        trackLeave()
    }

    private func trackLeave() {
        guard let pointer else { return }
        let stays = pointer.held || Desktop.window(of: screen).documents?.showsMenu == true || pointer.point.map {
            frame.insetBy(dx: -Self.reach, dy: -Self.reach).contains($0) || control?.contains($0) == true
        } == true
        if !stays, leftAt == nil { loom_host_redraw() }
        leftAt = stays ? nil : leftAt ?? .infinity
    }

    func pointerLeft(at time: Double) -> Bool {
        guard let left = leftAt.map({ min($0, time) }) else { return false }
        leftAt = left
        let rest = Self.patience - (time - left)
        if rest > 0 { loom_host_wake(rest) }
        return rest <= 0
    }

    func followAnchor(in size: CGSize, tracksPointer: Bool) -> Bool {
        let corner = body.window?.root.frame.origin ?? .zero
        guard let visible = anchor?.visibleFrame()?.offsetBy(dx: -corner.x, dy: -corner.y) else { return false }
        if visible != control {
            control = visible
            let before = frame
            place(in: size)
            if frame != before { loom_host_redraw() }
        }
        if tracksPointer { trackLeave() }
        return true
    }
}
#endif
