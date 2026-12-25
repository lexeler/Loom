import AppKit

private final class ScrollClipView: NSClipView {
    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var backgroundColor: NSColor {
        get { .clear }
        set { super.backgroundColor = .clear }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func isAccessibilityElement() -> Bool { false }

    override func accessibilityParent() -> Any? {
        LoomView.accessibilityTreeEnabled() ? super.accessibilityParent() : nil
    }
}

public extension ScrollView {
    func adoptOverlayScroller() {
        (drawsBackground, contentView.drawsBackground) = (false, false)
        (hasVerticalScroller, autohidesScrollers, scrollerStyle) = (true, true, .overlay)
        (verticalScrollElasticity, automaticallyAdjustsContentInsets) = (.allowed, false)
    }
}

open class ScrollView: NSScrollView {
    public var applyExternalScroll: ((NSEvent) -> Bool)? = nil
    public var onScroll: (() -> Void)?
    public var offset: CGPoint {
        get { contentView.bounds.origin }
        set {
            contentView.scroll(to: newValue)
            reflectScrolledClipView(contentView)
        }
    }
    public var clips = true {
        didSet {
            layer?.masksToBounds = clips
            contentView.layer?.masksToBounds = clips
        }
    }
    public var hitTestRedirect: ((NSView, NSPoint) -> NSView?)?

    override public static var isCompatibleWithResponsiveScrolling: Bool { true }
    open override var mouseDownCanMoveWindow: Bool { false }
    open override func isAccessibilityElement() -> Bool { false }
    open override func accessibilityParent() -> Any? {
        LoomView.accessibilityTreeEnabled() ? super.accessibilityParent() : nil
    }

    override public init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let clipView = ScrollClipView(frame: contentView.frame)
        contentView = clipView
        automaticallyAdjustsContentInsets = false
        if responds(to: NSSelectorFromString("setAllowedPocketEdges:")) {
            setValue(0, forKey: "allowedPocketEdges")
        }
        drawsBackground = false
        layerContentsRedrawPolicy = .never
        autoresizingMask = []
        wantsLayer = true
        layer?.backgroundColor = LoomView.defaultBackgroundColor()
        scrollerStyle = .overlay
    }

    open override var wantsUpdateLayer: Bool { true }
    open override func updateLayer() {}

    open override func hitTest(_ point: NSPoint) -> NSView? {
        LoomMediaScrollInputPolicy.hitTarget(super.hitTest(point)) { hitTestRedirect?($0, point) }
    }

    open override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        onScroll?()
    }

    open override func scrollWheel(with event: NSEvent) {
        guard LoomMediaScrollInputPolicy.forwardsWheel(
            in: window,
            applyExternalScroll: { applyExternalScroll?(event) == true },
            isLiveSwiping: { LoomView.isWindowLiveSwiping($0) }
        ) else { return }
        super.scrollWheel(with: event)
    }

    open override var scrollerStyle: NSScroller.Style {
        set { super.scrollerStyle = .overlay }
        get { .overlay }
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        assert(Thread.isMainThread)
    }
}
