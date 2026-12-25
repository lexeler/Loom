#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public struct InteractionContentAnchor {
    public struct Region {
        public let view: LoomPlatformView
        public let rect: CGRect

        public init(view: LoomPlatformView, rect: CGRect) { (self.view, self.rect) = (view, rect) }

        public init(host: LoomHost, rect: CGRect) { self.init(view: host.hostView ?? LoomPlatformView(), rect: rect) }
    }

    public struct Resolved {
        public let screenFrame: CGRect
        fileprivate let view: LoomPlatformView
        fileprivate let region: CGRect?

        public func frame(in target: LoomPlatformView) -> CGRect? {
            InteractionContentAnchor.frame(in: target.window) { window in
                target.convert(CGRect(origin: window.convertPoint(fromScreen: screenFrame.origin), size: screenFrame.size), from: nil)
            }
        }

        public func snapshotView() -> LoomPlatformView? {
            let area = region ?? view.bounds, snapshot = LoomHostView(frame: CGRect(origin: .zero, size: area.size))
            snapshot.layer?.contents = picture(in: area)
            return snapshot
        }

        public func transitionImage() -> LoomImage? {
            let area = region ?? view.bounds
            return picture(in: area).map { LoomImage($0, size: area.size) }
        }

        private func picture(in area: CGRect) -> LoomPixelImage? {
            region == nil && (view as? LoomInteractionView)?.capturesSnapshot == false ? nil : view.picture(in: area)
        }
    }

    private let source: () -> (view: LoomPlatformView, region: CGRect?)?

    public init(view: LoomPlatformView) { source = { [weak view] in view.map { ($0, nil) } } }

    public init(host: LoomHost) { self.init(view: host.hostView ?? LoomPlatformView()) }

    public init(region: @escaping () -> Region?) { source = { region().map { ($0.view, $0.rect) } } }

    public func child(_ index: Int) -> InteractionContentAnchor? {
        source().flatMap { Self.child(index, in: $0.view.subviews) }.map(Self.init(view:))
    }

    public var isAttached: Bool { source()?.view.window != nil }

    public func resolve() -> Resolved? {
        guard let source = source(), let screenFrame = Self.resolve(in: source.view.window, rect: source.region ?? source.view.bounds, convert: { window, rect in
            let shown = source.view.convert(rect, to: nil)
            return CGRect(origin: window.convertPoint(toScreen: shown.origin), size: shown.size)
        }) else { return nil }
        return Resolved(screenFrame: screenFrame, view: source.view, region: source.region)
    }
}
#endif
