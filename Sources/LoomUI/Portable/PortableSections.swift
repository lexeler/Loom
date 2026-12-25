#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

extension LoomView {
    static var liveSections = LoomWeakSet<LoomSections>()
    public static var isScrollInverted: Bool { LoomSwipeInput.isInverted }
}

extension LoomSections {
    private final class Slot: LoomHostFramedControl {
        let view: LoomHostView
        var mountHost: LoomHost { view }
        init(_ view: LoomHostView) { self.view = view }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    final class Host {
        var contents: [LoomHostView?]
        var rightToLeft: Bool?

        init(_ contents: [LoomHostView?]) { self.contents = contents }

        func hasContent(_ index: Int) -> Bool { contents[index] != nil }
        func slot(_ index: Int) -> LoomNativeControl? { contents[index].map(Slot.init) }

        func mount(_ order: [Int], in view: LoomHostView, update: () -> Void) {
            let mounted = Set(view.subviews.map(ObjectIdentifier.init))
            update()
            let stack = order.compactMap { contents[$0] }.filter { $0.superview === view }
            for mount in SectionPages.mounts(stack.map { mounted.contains(ObjectIdentifier($0)) }) {
                view.addSubview(stack[mount.page], positioned: .below, relativeTo: stack[mount.above])
            }
        }

        func prepare(_ index: Int, in frame: CGRect, alpha: CGFloat) {
            contents[index]?.frame = frame
            contents[index]?.alphaValue = alpha
        }

        func show(_ index: Int, in frame: CGRect) {
            guard let content = contents[index] else { return }
            content.alphaValue = 1
            if content.frame != frame { content.frame = frame }
        }

        func stop(_ index: Int) { contents[index]?.stopSliding() }
        func settlingX(_ index: Int) -> CGFloat? { contents[index].flatMap { $0.isSliding ? $0.shownFrame.minX : nil } }

        func move(_ index: Int, to origin: CGPoint, completion: ((Bool) -> Void)? = nil) {
            guard let content = contents[index] else { return }
            let from = content.shownFrame.origin
            content.stopSliding()
            content.setFrameOrigin(origin)
            guard from != origin else { completion?(true); return }
            let spring = LoomAnimationTiming(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: LoomSections.settleDuration, delay: 0)
            content.slide(from: CGPoint(x: from.x - origin.x, y: from.y - origin.y), spring, completion: completion)
        }
    }

    public convenience init(frame: CGRect, pages: [LoomHostView], selected: Int = 0) {
        precondition(!pages.isEmpty)
        self.init(frame: frame, host: Host(pages), selected: selected, hostsContent: false)
    }

    public convenience init(frame: CGRect, count: Int, selected: Int = 0) {
        self.init(frame: frame, host: Host(Array(repeating: nil, count: LoomSectionsPlan.clampedPageCount(count))), selected: selected, hostsContent: true)
    }

    public static func hosting(_ view: LoomHostView) -> LoomSections? { LoomView.liveSections.live.first { $0.view === view } }
    var rightToLeft: Bool { host.rightToLeft ?? LoomView.interfaceRightToLeft }
    var isInWindow: Bool { view.window != nil }
    func isOwnWindow(_ window: LoomHostWindow?) -> Bool { window === view.window }

    func pointInView(_ point: CGPoint?) -> CGPoint? {
        guard let window = view.window else { return nil }
        return view.convert(point ?? window.mouseLocationOutsideOfEventStream, from: nil)
    }

    public func content(at index: Int) -> LoomHostView? { host.contents.indices.contains(index) ? host.contents[index] : nil }

    public func setContent(_ content: LoomHostView?, at index: Int) {
        guard hostsContent, host.contents.indices.contains(index), host.contents[index] !== content else { return }
        host.contents[index] = content
        contentChanged(at: index) { placement in
            guard let content else { return }
            content.removeFromSuperview()
            content.frame = placement == .page ? pageFrame(index) : CGRect(origin: .zero, size: bounds.size)
            content.alphaValue = LoomSectionsPlan.contentAlpha(isParked: placement == .parked)
        }
    }

    func configureHost() {
        view.backgroundToken = "clear"
        (view.masksToBounds, view.autoresizesSubviews, view.acceptsFocus) = (false, false, false)
    }
}
#endif
