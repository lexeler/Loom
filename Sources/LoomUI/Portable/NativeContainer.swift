import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

#if LOOM_PORTABLE
public final class LoomNativeContainerView: LoomHostView {
    public internal(set) var mirror = CGPoint(x: 1, y: 1) { didSet { if mirror != oldValue { LoomHostMotion.requestFrame(in: window) } } }
    private let content: LoomHostView?
    private let takesHits: Bool

    init(_ content: LoomHostView?, takesHits: Bool) {
        self.content = content
        self.takesHits = takesHits
        super.init(frame: content?.frame ?? .zero)
        guard let content else { return }
        content.frame = bounds
        addSubview(content)
    }

    required convenience public init(frame: CGRect) {
        self.init(nil, takesHits: false)
        self.frame = frame
    }

    func setMirror(_ scale: CGPoint) { mirror = scale }

    public override func hitTest(_ point: CGPoint) -> LoomHostView? { takesHits ? super.hitTest(point) : nil }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        if let content, content.superview === self { content.frame = bounds }
    }
}

extension LoomNativeContainerView {
    static func holding(_ control: LoomNativeControl) -> LoomNativeContainerView {
        LoomNativeContainerView(control.mountHost.hostView, takesHits: control.hitPolicy != .none)
    }

    func move(to frame: CGRect, curve: LoomCurve?, with control: LoomNativeControl) {
        if let content = control.mountHost.hostView, content.superview === self { content.place(in: CGRect(origin: .zero, size: frame.size), curve) }
        place(in: frame, curve)
    }
}
#endif

public class LoomNativeContainer: LoomNativeMotionControl {
    public let control: LoomNativeControl
    private let container: LoomNativeContainerView

    public static func wrapping(_ control: LoomNativeControl) -> LoomNativeContainer {
        control is LoomNativePlaybackControl ? LoomNativePlaybackContainer(control) : LoomNativeContainer(control)
    }

    fileprivate init(_ control: LoomNativeControl) {
        self.control = control
        container = .holding(control)
    }

    public var view: LoomPlatformView { container }
    public var mountHost: LoomHost { container }
    public var hitPolicy: LoomNativeHitPolicy { control.hitPolicy }
    public var followsAncestorOpacity: Bool { control.followsAncestorOpacity }
    public var followsAncestorMotion: Bool { control.followsAncestorMotion }
    public var clipsToScrollViewport: Bool { control.clipsToScrollViewport }
    public func frame(for rect: CGRect) -> CGRect { control.frame(for: rect) }
    public func move(to frame: CGRect, curve: LoomCurve?) { container.move(to: frame, curve: curve, with: control) }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        control.update(element, theme: theme, animated: animated)
        let style = element.style
        container.setMirror(LoomNativeContainerPlan.mirrorScale(scaleX: style.scaleX, scaleY: style.scaleY))
        round(style, animated: animated)
    }

    private func round(_ style: ElementStyle, animated: Bool) {
        guard let layer = container.layer else { return }
        let plan = LoomSlotSurfacePlan(style), corners = LoomPlatformCorners(rawValue: plan.corners?.mask ?? LoomCornerGeometry.wholeMask)
        if layer.maskedCorners != corners { layer.maskedCorners = corners }
        layer.loomContinuousCorners = plan.continuousCorners
        let current = layer.cornerRadius
        guard current != plan.cornerRadius else { return }
        let shown = layer.shownCornerRadius
        LoomLayerTransaction.still { layer.cornerRadius = plan.cornerRadius }
        guard LoomNativeContainerPlan.shouldAnimateCornerRadius(current: current, next: plan.cornerRadius, animated: animated, animationDuration: style.animation) else { return }
        layer.apply(style.animationCurve ?? LoomCurve(kind: .timing("default"), duration: style.animation, delay: 0), keyPath: "cornerRadius", from: shown, to: plan.cornerRadius)
    }
}

final class LoomNativePlaybackContainer: LoomNativeContainer, LoomNativePlaybackControl {
    var playsInBackgroundWindow: Bool { (control as? LoomNativePlaybackControl)?.playsInBackgroundWindow ?? false }
    func setPlayable(_ playable: Bool) { (control as? LoomNativePlaybackControl)?.setPlayable(playable) }
}
