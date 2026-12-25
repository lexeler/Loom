import Foundation
import LoomCore

#if LOOM_PORTABLE
import LoomNavigation

public protocol LoomAttachedContent: AnyObject {
    var attachedHost: LoomHost? { get }
}

public extension LoomAttachedContent {
    var host: LoomPlatformView? { attachedHost?.hostView }
}

public extension LoomHostLayer {
    var appKitLayer: SimpleLayer? { self as? SimpleLayer }
}

public extension Element {
    var appKitLayer: SimpleLayer? { renderObject as? SimpleLayer }
    var isMounted: Bool { (renderObject as? LoomHostLayer)?.appKitLayer?.superlayer != nil }
}
#else
import LoomCoreAnimationCA
#endif

open class LoomHostedArtwork: LoomInlineMedia, LoomLayerProvider, LoomAttachedContent {
    public let nativeContent: LoomHostLayer
    public let playsMedia: Bool
    public let playbackVisibleAncestorID: String?
    public private(set) weak var attachedHost: LoomHost?
    public private(set) var isPlayable = false
    #if LOOM_PORTABLE
    public private(set) var colorSpace = LoomRasterSpace.sRGB
    #else
    public private(set) var colorSpace = CGColorSpaceCreateDeviceRGB()
    #endif

    public init(_ layer: LoomHostLayer = SimpleLayer(), playsMedia: Bool = true, visibleAncestor: String? = nil) {
        (nativeContent, self.playsMedia, playbackVisibleAncestorID) = (layer, playsMedia, visibleAncestor)
    }

    open func arrange(_ element: Element, size: CGSize, scale: CGFloat, theme: LoomTheme) {}
    open func hostChanged() {}
    open func playbackChanged() {}

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        colorSpace = space
        arrange(element, size: size, scale: scale, theme: theme)
    }

    public func attached(to host: LoomHost?) {
        attachedHost = host
        hostChanged()
    }

    public func setPlayable(_ playable: Bool) {
        isPlayable = playable
        playbackChanged()
    }
}
