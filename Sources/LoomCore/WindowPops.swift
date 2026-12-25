import Foundation
import LoomGeometry

public enum LoomWindowPopTiming {
    public static let fade = 0.2
    public static let scale = 0.3
    public static let hide = 0.3
    package static let fadeCurve = LoomTiming.named("default")
    package static let scaleCurve = LoomTiming.named("easeInOut")
}

package protocol WindowPopHost: AnyObject {
    associatedtype PopContent
    func makeKeyAndOrderFront(_ sender: Any?)
    func orderFrontRegardless()
    func orderOut(_ sender: Any?)
    func startPop(_ content: PopContent?)
    func whenOpen(_ play: @escaping () -> Void)
    func scalePop(_ content: PopContent, hiding: Bool, _ curve: LoomCurve)
    func fadePop(to opacity: CGFloat, _ timing: LoomTiming, duration: Double, completion: @escaping () -> Void)
    func endPop(_ content: PopContent?)
}

package final class WindowPopMotion<Window: WindowPopHost> {
    private var pops = WindowPops<Window>()

    package init() {}

    package func cancel(_ window: Window) { pops.show(window) }

    package func show(_ window: Window, content: Window.PopContent?, fade: Double, scale: Double) {
        pops.show(window)
        window.startPop(content)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        window.whenOpen { [self, weak window] in
            if let window { play(window, content, hiding: false, fade: fade, scale: scale) {} }
        }
    }

    package func hide(_ window: Window, content: Window.PopContent?, duration: Double, completion: (() -> Void)?) {
        let hide = pops.hide(window)
        play(window, content, hiding: true, fade: duration, scale: duration) { [self] in
            if pops.finish(hide, of: window) {
                window.orderOut(nil)
                window.endPop(content)
            }
            completion?()
        }
    }

    private func play(_ window: Window, _ content: Window.PopContent?, hiding: Bool, fade: Double, scale: Double, completion: @escaping () -> Void) {
        if let content { window.scalePop(content, hiding: hiding, .timed(LoomWindowPopTiming.scaleCurve, duration: scale, delay: 0)) }
        window.fadePop(to: hiding ? 0 : 1, LoomWindowPopTiming.fadeCurve, duration: fade, completion: completion)
    }
}

package struct WindowPops<Window: AnyObject> {
    private struct Hide {
        weak var window: Window?
        let id: Int
    }

    private var hides: [Hide] = []
    private var lastID = 0

    package init() {}

    package var count: Int { hides.count }

    package mutating func show(_ window: Window) {
        hides.removeAll { $0.window == nil || $0.window === window }
    }

    package mutating func hide(_ window: Window) -> Int {
        show(window)
        lastID += 1
        hides.append(Hide(window: window, id: lastID))
        return lastID
    }

    package mutating func finish(_ hide: Int, of window: Window) -> Bool {
        guard let index = hides.firstIndex(where: { $0.id == hide && $0.window === window }) else { return false }
        hides.remove(at: index)
        return true
    }
}

package struct WindowPopScale: Equatable {
    package static let away: CGFloat = 1.04

    package let from: LoomTransform3D
    package let to: LoomTransform3D
    package let holds: Bool

    package init?(hiding: Bool, reducesMotion: Bool, size: CGSize, anchor: CGPoint = .zero, scale: CGFloat?) {
        guard !reducesMotion else { return nil }
        let pivot = PixelPivot(size: size, scale: scale ?? 2, anchor: anchor)
        from = pivot.scaled(hiding ? 1 : Self.away)
        to = pivot.scaled(hiding ? Self.away : 1)
        holds = hiding
    }
}
