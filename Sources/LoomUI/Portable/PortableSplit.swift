#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

public typealias LoomSplitCursor = String

extension LoomView {
    static var liveSplits = LoomWeakSet<LoomSplit>()
}

extension LoomSplit {
    final class Host {
        static let leftCursor = "resizeLeft", rightCursor = "resizeRight"
        static var reducesMotion: Bool { LoomView.input.reducesMotion }

        let trailingContainer = LoomHostView(frame: .zero)
        var rightToLeft: Bool?
        private weak var resized: LoomView?

        func beginHandleLiveResize(in view: LoomView) {
            guard resized == nil, !view.inLiveResize else { return }
            resized = view
            view.liveResizeChanged(true)
        }

        func endHandleLiveResize() {
            resized?.liveResizeChanged(false)
            resized = nil
        }

        static func position(_ view: LoomHostView) -> CGPoint? { view.frame.origin }
        static func movingPosition(_ view: LoomHostView) -> CGPoint? { view.isSliding ? view.shownFrame.origin : nil }

        static func layout(_ view: LoomHostView) { view.layoutSubtreeIfNeeded() }

        func roundTrailing(_ radius: CGFloat) { trailingContainer.cornerRadius = radius }

        func slide(_ view: LoomHostView, from previous: CGPoint, _ metrics: LoomRecord) {
            view.stopSliding()
            let offset = CGPoint(x: previous.x - view.frame.minX, y: previous.y - view.frame.minY)
            guard offset != .zero else { return }
            let curve = metrics.layoutName("sidebarCurve")
            view.slide(from: offset, .named(curve == "easeInEaseOut" ? "easeInOut" : curve, metrics.dimension("slide")), completion: nil)
        }
    }

    public var userInterfaceLayoutDirection: LoomInterfaceDirection {
        get { rightToLeft ? .rightToLeft : .leftToRight }
        set {
            host.rightToLeft = newValue == .rightToLeft
            needsLayout = true
        }
    }

    var rightToLeft: Bool { host.rightToLeft ?? LoomView.interfaceRightToLeft }

    public var isHidden: Bool {
        get { view.isHidden }
        set { view.isHidden = newValue }
    }

    public func layoutSubtreeIfNeeded() { view.layoutSubtreeIfNeeded() }

    var window: LoomViewWindow? { view.window }

    func configureHost(corner: CGFloat) {
        view.backgroundToken = "clear"
        (view.masksToBounds, view.autoresizesSubviews, view.acceptsFocus) = (false, false, false)
        view.autoresizingMask = [.width, .height]
        view.nativesFollowPaintOrder = true
        view.setPointerCursor { [weak self] point in
            guard let self, inHandle(point), delegate?.splitViewIsCanMinimisize() == true else { return nil }
            return resizeCursor
        }
        host.trailingContainer.cornerRadius = corner
        host.trailingContainer.autoresizingMask = [.minXMargin, .height]
    }

    func showResizeCursor() {}

    var animationsVisible: Bool {
        SplitInteractionPolicy.visible(clock: clockNow != nil, window: window, assumed: LoomFrameClock.assumeVisible, showing: { $0.isVisible }, minimized: { _ in false },
                                       hidden: view.isHiddenOrHasHiddenAncestor, empty: bounds.isEmpty)
    }
}
#endif
