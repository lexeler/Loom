#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

enum LoomPointerTracking {
    private static var views = LoomWeakSet<LoomView>()
    private static weak var pressed: LoomHostView?

    static func follow(_ view: LoomView) {
        if view.onHostPointerMove == nil, view.plugins.isEmpty { views.remove(view) } else { views.insert(view) }
    }

    static func receiver(of event: LoomInputEvent, in window: LoomViewWindow) -> LoomHostView? {
        let held = pressed?.window === window ? pressed : nil
        if event.eventKind == .primaryUp { pressed = nil }
        if event.eventKind == .primaryDragged || event.eventKind == .primaryUp && held != nil { return held }
        let hit = window.root.hitTest(event.locationInWindow)
        if event.eventKind == .primaryDown { pressed = hit }
        return hit
    }

    static func track(_ event: LoomInputEvent, in window: LoomViewWindow, reportsMoves: Bool) {
        if event.eventKind == .primaryDown { pressed = nil }
        let isHeld: Bool
        switch event.eventKind {
        case .moved, .exited, .primaryUp, .secondaryUp, .otherUp: isHeld = false
        case .primaryDragged, .secondaryDragged, .otherDragged: isHeld = true
        default: return
        }
        let point = event.locationInWindow
        let tracked = views.live.filter { $0.window === window && (!isHeld || $0.tracksPointerDuringDrag) }
            .map { (view: $0, isInside: event.eventKind != .exited && $0.tracksPointer(at: point)) }
        for entry in tracked where !entry.isInside && entry.view.isPointerInside {
            entry.view.isPointerInside = false
            if entry.view.onHostPointerMove == nil { entry.view.pointerMoved(to: nil) } else { entry.view.mouseExited(with: event) }
        }
        for entry in tracked where entry.isInside && (!entry.view.isPointerInside || reportsMoves && event.eventKind == .moved) {
            entry.view.isPointerInside = true
            if entry.view.onHostPointerMove == nil { entry.view.pointerMoved(to: entry.view.convert(point, from: nil)) } else { entry.view.mouseMoved(with: event) }
        }
    }
}

private extension LoomView {
    func tracksPointer(at point: CGPoint) -> Bool {
        guard let window, LoomPortableInput.shared.isActive, tracksPointerInActiveApp || window.isKeyWindow, !isHiddenOrHasHiddenAncestor else { return false }
        let isInside = pointerTrackingRects.map { rects in rects.contains { $0.contains(convert(point, from: nil)) } } ?? isVisible(at: point)
        return isInside && !isCovered(at: point)
    }

    func isVisible(at point: CGPoint) -> Bool {
        bounds.contains(convert(point, from: nil)) && !sequence(first: self as LoomHostView, next: \.superview).dropFirst().contains { $0.masksToBounds && !$0.bounds.contains($0.convert(point, from: nil)) }
    }

    func isCovered(at point: CGPoint) -> Bool {
        sequence(first: self as LoomHostView, next: \.superview).contains { view in
            guard let parent = view.superview, let index = parent.subviews.lastIndex(where: { $0 === view }) else { return false }
            let place = parent.convert(point, from: nil)
            return parent.subviews[(index + 1)...].contains { $0.hitTest(place) != nil }
        }
    }
}
#endif
