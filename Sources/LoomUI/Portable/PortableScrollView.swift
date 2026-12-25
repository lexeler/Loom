#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public extension LoomHostView {
    var enclosingScrollView: ScrollView? {
        var parent = superview
        while let view = parent {
            if let scroll = view as? ScrollView { return scroll }
            parent = view.superview
        }
        return nil
    }

    @discardableResult
    func scrollToVisible(_ rect: CGRect) -> Bool {
        guard let scroll = enclosingScrollView, let document = scroll.documentView, isDescendant(of: document),
              !rect.isNull, !rect.isInfinite else { return false }
        let clip = scroll.contentView
        let target = convert(rect, to: clip)
        guard target.minX.isFinite, target.maxX.isFinite, target.minY.isFinite, target.maxY.isFinite else { return false }
        func shift(_ leading: CGFloat, _ trailing: CGFloat) -> CGFloat {
            if leading > 0 && trailing > 0 { return min(leading, trailing) }
            if leading < 0 && trailing < 0 { return max(leading, trailing) }
            return 0
        }
        let before = scroll.offset
        let insets = scroll.contentInsets
        let minX = insets.left, maxX = clip.bounds.width - insets.right
        let minY = insets.top, maxY = clip.bounds.height - insets.bottom
        let dx = minX < maxX ? shift(target.minX - minX, target.maxX - maxX) : 0
        let dy = minY < maxY ? shift(target.minY - minY, target.maxY - maxY) : 0
        guard dx != 0 || dy != 0 else { return false }
        scroll.offset = CGPoint(x: before.x + dx, y: before.y + dy)
        return scroll.offset != before
    }
}

open class ScrollView: LoomHostView {
    public enum Elasticity { case automatic, none, allowed }

    public final class ClipView: LoomHostView {
        fileprivate let plane = LoomHostView()
        fileprivate var insets = NSEdgeInsets()

        fileprivate var document: LoomHostView? {
            didSet {
                guard document !== oldValue else { return }
                oldValue?.removeFromSuperview()
                if let document { plane.addSubview(document) }
            }
        }

        public var postsBoundsChangedNotifications = true
        public var documentRect: CGRect { bounds.union(document?.frame ?? .zero) }

        public var documentVisibleRect: CGRect {
            guard let document else { return .zero }
            return CGRect(origin: offset, size: frame.size).offsetBy(dx: -document.frame.minX, dy: -document.frame.minY)
        }

        public var offset: CGPoint { CGPoint(x: -plane.frame.minX, y: -plane.frame.minY) }

        public func scroll(to point: CGPoint) {
            let area = documentRect
            func kept(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { value.isFinite ? max(low, min(value, max(low, high))) : low }
            let previous = plane.frame.origin
            plane.setFrameOrigin(CGPoint(x: -kept(point.x, area.minX - insets.left, area.maxX + insets.right - bounds.width), y: -kept(point.y, area.minY - insets.top, area.maxY + insets.bottom - bounds.height)))
            if plane.frame.origin != previous { boundsChanged() }
        }

        public override func frameSizeDidChange(from previous: CGSize) {
            super.frameSizeDidChange(from: previous)
            boundsChanged()
        }

        private func boundsChanged() {
            guard postsBoundsChangedNotifications else { return }
            NotificationCenter.default.post(name: Self.boundsDidChangeNotification, object: self)
        }
    }

    public let contentView = ClipView()
    public var applyExternalScroll: ((LoomInputEvent) -> Bool)?
    public var onScroll: (() -> Void)?
    public var contentInsets: NSEdgeInsets {
        get { contentView.insets }
        set {
            let previous = offset
            let isAtLeading = previous.x <= -contentInsets.left
            let isAtTop = previous.y <= -contentInsets.top
            contentView.insets = newValue
            offset = CGPoint(x: isAtLeading ? -newValue.left : previous.x, y: isAtTop ? -newValue.top : previous.y)
        }
    }

    public func adoptOverlayScroller() { verticalScrollElasticity = .allowed }
    public var hitTestRedirect: ((LoomHostView, CGPoint) -> LoomHostView?)?
    public var verticalScrollElasticity = Elasticity.automatic
    public var clips = true { didSet { (masksToBounds, contentView.masksToBounds) = (clips, clips) } }
    private var resizing: NSObjectProtocol?

    required public init(frame: CGRect) {
        super.init(frame: frame)
        contentView.frame = bounds
        (contentView.plane.masksToBounds, contentView.plane.isEventLess) = (false, true)
        contentView.addSubview(contentView.plane)
        addSubview(contentView)
    }

    deinit { resizing.map(NotificationCenter.default.removeObserver) }

    public var documentView: LoomHostView? {
        get { contentView.document }
        set {
            guard contentView.document !== newValue else { return }
            contentView.document = newValue
            resizing.map(NotificationCenter.default.removeObserver)
            resizing = newValue.map { view in
                NotificationCenter.default.observe(Self.frameDidChangeNotification, of: view) { [weak self] in self.map { $0.offset = $0.offset } }
            }
            offset = CGPoint(x: -contentInsets.left, y: -contentInsets.top)
        }
    }

    public var documentVisibleRect: CGRect { contentView.documentVisibleRect }

    public var offset: CGPoint {
        get { contentView.offset }
        set {
            let old = contentView.offset
            contentView.scroll(to: newValue)
            if contentView.offset != old { onScroll?() }
        }
    }

    open override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        contentView.frame = bounds
        offset = contentView.offset
    }

    open override func hitTest(_ point: CGPoint) -> LoomHostView? {
        LoomMediaScrollInputPolicy.hitTarget(super.hitTest(point)) { hitTestRedirect?($0, point) }
    }

    open override func viewWillMove(toWindow next: LoomViewWindow?) {
        super.viewWillMove(toWindow: next)
        window?.router.removeAll(of: self)
        next?.router.setPointer(.scroll, with: self, priority: .low) { [weak self] event in self?.takesWheel(event) == true ? .invoked : .rejected }
    }

    open override func scrollWheel(with event: LoomInputEvent) {
        if !scrolls(event) { super.scrollWheel(with: event) }
    }

    private func scrolls(_ event: LoomInputEvent) -> Bool {
        guard applyExternalScroll?(event) != true else { return true }
        let before = offset
        offset = CGPoint(x: before.x - event.scrollingDeltaX, y: before.y - event.scrollingDeltaY)
        return offset != before
    }

    private func takesWheel(_ event: LoomInputEvent) -> Bool {
        guard !isHiddenOrHasHiddenAncestor, let hit = window?.root.hitTest(event.locationInWindow), hit.isDescendant(of: self) else { return false }
        return scrolls(event)
    }
}
#endif
