#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public typealias LoomPlatformLayer = SimpleLayer

extension SimpleLayer: Equatable {
    public static func == (a: SimpleLayer, b: SimpleLayer) -> Bool { a === b }
}

public typealias LoomPlatformCorners = CACornerMask

public extension LoomDocumentModal.Region {
    init(host: LoomHost, rect: CGRect, cornerRadius: CGFloat = 0, onHold: ((Bool) -> Void)? = nil, landing: (() -> LoomHostLayer?)? = nil) {
        self.init(view: host.hostView ?? LoomPlatformView(), rect: rect, cornerRadius: cornerRadius, onHold: onHold, landingLayer: landing.map { layer in { layer() as? LoomPlatformLayer } })
    }
}

public enum LoomModalMorph {
    public static let allCorners = LoomPlatformCorners.all
    public static var reduceMotion: () -> Bool = { LoomPortableInput.shared.reducesMotion }
    public static var beep: () -> Void = {}
}

extension LoomDocumentModal {
    static let platform = PlatformHost(reduceMotion: { LoomModalMorph.reduceMotion() }, morph: engineMorph, hold: { hideSource($0) }, arrowCursor: {}, prepare: { _, attach in attach(); return {} },
                                       controlImage: controlImage, displayedBounds: { $0.bounds }, controlShape: controlShape, overlayRoot: LoomModalView.isOverlayRoot,
                                       floatsAbove: { LoomModalView.floatsAboveModals($0) })

    static func engineMorph(_ request: MorphRequest) -> LoomDocumentModalMorphing? {
        if let bubble = LoomModalBubble(request) { return bubble }
        request.completion()
        return nil
    }

    private static func controlImage(_ view: LoomHostView, _ rect: CGRect?) -> LoomPixelImage? {
        let area = rect ?? view.bounds
        return view.window != nil && ModalMorphCapture.hasArea(area.size) ? view.picture(in: area) : nil
    }

    private static func controlShape(_ view: LoomHostView) -> (radius: CGFloat, corners: LoomPlatformCorners) {
        LoomModalMorphGeometry.controlShape(root: view, allCorners: .all, boundsSize: { $0.bounds.size }, overrideRadius: { _ in nil }, providedShape: {
            if let shape = $0 as? LoomMorphCornerProviding { return (shape.morphCornerRadius, shape.morphCorners) }
            return $0.cornerRadius > 0 ? ($0.cornerRadius, $0.maskedCorners) : nil
        }, layerCornerRadius: { ($0 as? LoomLayerView)?.hosted.cornerRadius ?? 0 }, children: { $0.subviews })
    }
}

extension LoomHostView: ModalHeldSource {
    var hostsVisualEffect: Bool { false }

    var heldOpacity: Float? {
        get { Float(alphaValue) }
        set { if let newValue { alphaValue = CGFloat(newValue) } }
    }

    func holdDidChange(_ isHeld: Bool) { (self as? LoomMorphHoldObserving)?.morphHoldDidChange(isHeld) }
}

extension LoomModalStage {
    func focus(_ target: LoomFocusTarget?) { window.makeFirstResponder(target) }

    func rect(fromScreen rect: CGRect, in view: LoomHostView) -> CGRect { view.convert(CGRect(origin: window.convertPoint(fromScreen: rect.origin), size: rect.size), from: nil) }
}

extension LoomHost {
    func addHost(_ child: LoomHost, below sibling: LoomHost? = nil) {
        guard let parent = hostView, let child = child.hostView else { return }
        parent.addSubview(child, positioned: sibling == nil ? .above : .below, relativeTo: sibling?.hostView)
    }

    func place(at origin: CGPoint) { frame.origin = origin }
}

extension LoomHostWindow {
    var isComposing: Bool { false }
}

public typealias LoomDocumentModalBase = LoomHostView

extension LoomDocumentModalView {
    public var view: LoomHostView { self }
    var outline: CGFloat { get { cornerRadius } set { cornerRadius = newValue } }

    static func of(_ view: LoomHostView) -> LoomDocumentModalView? { view as? LoomDocumentModalView }

    static func makeContentView() -> LoomHostView {
        let view = LoomHostView(frame: .zero)
        view.isEventLess = true
        return view
    }

    func configureChrome() { autoresizingMask = [.width, .height] }
    func attachContainerHost() { loomView.takeSubview(containerHost) }
    func prepareContentRefresh() { loomView.updateNow() }
    public static func joinRunLoopCommit() {}
    func fly(_ content: LoomHostView, to rect: CGRect) {}
    func fly(_ layer: SimpleLayer, from rect: CGRect, of source: LoomHostView, to destination: CGRect) {}
    func mirrorFlightKeyframe(of id: String, onto flight: SimpleLayer, holdsLastFrame: Bool, completion: (() -> Void)?) -> Bool { false }
    func mirrorElementKeyframes(onto elements: [String: [String]]) {}
}
#endif
