#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomNativeContainerView: LoomHostView {
    public internal(set) var mirror = CGPoint(x: 1, y: 1) { didSet { if mirror != oldValue { LoomHostMotion.requestFrame() } } }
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

    public override func hitTest(_ point: CGPoint) -> LoomHostView? { takesHits ? super.hitTest(point) : nil }

    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        if let content, content.superview === self { content.frame = bounds }
    }
}

public class LoomNativeContainer: LoomNativeMotionControl {
    public let control: LoomNativeControl
    private let container: LoomNativeContainerView

    public static func wrapping(_ control: LoomNativeControl) -> LoomNativeContainer {
        control is LoomNativePlaybackControl ? LoomNativePlaybackContainer(control) : LoomNativeContainer(control)
    }

    fileprivate init(_ control: LoomNativeControl) {
        self.control = control
        container = LoomNativeContainerView(control.mountHost.hostView, takesHits: control.hitPolicy != .none)
    }

    public var view: LoomHostView { container }
    public var mountHost: LoomHost { container }
    public var hitPolicy: LoomNativeHitPolicy { control.hitPolicy }
    public var followsAncestorOpacity: Bool { control.followsAncestorOpacity }
    public var followsAncestorMotion: Bool { control.followsAncestorMotion }
    public var clipsToScrollViewport: Bool { control.clipsToScrollViewport }
    public func frame(for rect: CGRect) -> CGRect { control.frame(for: rect) }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        control.update(element, theme: theme, animated: animated)
        let style = element.style, corners = LoomCornerGeometry(style.corners, fallback: style.cornerRadius)
        container.mirror = LoomNativeContainerPlan.mirrorScale(scaleX: style.scaleX, scaleY: style.scaleY)
        let largest = corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) }
        let radius = LoomNativeContainerPlan.resolvedCornerRadius(maxCornerRadius: largest, fallback: style.cornerRadius)
        if container.cornerRadius != radius { container.cornerRadius = radius }
    }

    public func move(to frame: CGRect, curve: LoomCurve?) {
        let shown = container.shownFrame.origin
        container.stopSliding()
        container.frame = frame
        guard let curve, curve.duration > 0, shown != frame.origin else { return }
        container.slide(from: CGPoint(x: shown.x - frame.minX, y: shown.y - frame.minY), curve, completion: nil)
    }
}

final class LoomNativePlaybackContainer: LoomNativeContainer, LoomNativePlaybackControl {
    var playsInBackgroundWindow: Bool { (control as? LoomNativePlaybackControl)?.playsInBackgroundWindow ?? false }
    func setPlayable(_ playable: Bool) { (control as? LoomNativePlaybackControl)?.setPlayable(playable) }
}
#endif
