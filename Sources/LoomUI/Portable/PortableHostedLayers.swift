#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

final class LoomMountedLayer {
    let element: Element
    var source: String
    var size: CGSize?
    let hosted: LoomHostedLayer
    let view: LoomLayerView
    private var shown = false

    var isCurrent: Bool { view.hosted.hostedMount === self }

    init?(_ element: Element, _ hosted: LoomHostedLayer) {
        guard let layer = hosted.mountLayer as? SimpleLayer else { return nil }
        let previous = layer.hostedMount
        (self.element, source, self.hosted) = (element, element.style.image, hosted)
        view = previous?.view ?? LoomLayerView(layer)
        layer.hostedMount = self
        if let previous {
            if previous.hosted === hosted { shown = previous.shown }
            else { previous.stop() }
        }
    }

    func setShown(_ value: Bool) {
        guard shown != value, let motion = hosted as? LoomHostedMotionLayer else { return }
        shown = value
        motion.setShown(value)
    }

    private var reattached: Bool {
        guard let mount = view.hosted.hostedMount else { return false }
        return mount !== self && mount.hosted === hosted
    }

    private func stop() {
        setShown(false)
        guard !reattached else { return }
        hosted.setPlayable(false)
        if !reattached { hosted.mount(in: nil) }
    }

    func unmount() {
        guard isCurrent else { return }
        stop()
        guard isCurrent else { return }
        view.removeFromSuperview()
        view.syncHost()
        if isCurrent { view.hosted.hostedMount = nil }
    }
}

extension LoomView {
    func offersHostedLayer(_ element: Element) -> Bool {
        hostedLayers != nil && (hostedLayerFilter?(element) ?? true)
    }

    func rebuildHostedLayers() {
        replaceMountedLayers(with: [])
        if committed { mountHostedLayers() }
    }

    private func replaceMountedLayers(with next: [LoomMountedLayer]) {
        let previous = mountedLayers
        mountedLayers = next
        for mounted in previous where !next.contains(where: { $0 === mounted }) { mounted.unmount() }
    }

    func mountHostedLayers() {
        defer { syncHostedPlayback() }
        guard let hostedLayers else { return }
        var shown: [LoomMountedLayer] = []
        func visit(_ element: Element) {
            guard !element.style.hidden else { return }
            if element.kind == .media, offersHostedLayer(element) {
                let known = mountedLayers.first {
                    $0.element === element && $0.isCurrent &&
                        LoomHostedLayersPlan.sourceChange(from: $0.source, to: element.style.image, isPlayback: $0.hosted is LoomHostedPlaybackLayer) != .replaces
                }
                known?.source = element.style.image
                if let mounted = known ?? hostedLayers(element).flatMap({ LoomMountedLayer(element, $0) }), mounted.isCurrent {
                    if known == nil {
                        addSubview(mounted.view)
                        mounted.hosted.mount(in: self)
                        mounted.view.syncHost()
                        (mounted.hosted as? LoomHostedPlaybackLayer)?.onPlaybackEvent = { [weak self, weak element] event in
                            guard let self, let element, let action = element.style.onChange else { return }
                            self.runtime.perform(action: action, on: element, arguments: [event])
                        }
                    }
                    shown.append(mounted)
                }
            }
            for child in element.children where element.hostsChosenAlternative(child) { visit(child) }
        }
        visit(runtime.root)
        replaceMountedLayers(with: shown)
        for mounted in shown where mounted.isCurrent { place(mounted) }
    }

    var isShown: Bool { window != nil || documentLayer?.isInHierarchy == true }

    func syncHostedLayers() {
        for mounted in mountedLayers where mounted.isCurrent { mounted.view.syncHost() }
        syncHostedPlayback()
    }

    func syncHostedPlayback() {
        syncNativePlayback()
        for mounted in mountedLayers where mounted.isCurrent {
            mounted.setShown(documentLayer != nil ? playsHostedLayers : isShown)
            if mounted.isCurrent, mounted.hosted.playsMedia {
                mounted.hosted.setPlayable(playsHostedLayers && playbackActive && (isShown || documentLayer != nil) && !isInactiveForPause(mounted.element))
            }
        }
    }

    private var hostedScale: CGFloat { documentLayer?.contentsScale ?? window?.backingScaleFactor ?? SimpleLayer.screenScale }

    func rescaleHostedLayers() {
        let scale = hostedScale
        for mounted in mountedLayers where mounted.isCurrent && mounted.view.hosted.contentsScale != scale { place(mounted) }
    }

    func drawingHostedLayers(over document: LoomPixelImage, scale: CGFloat) -> LoomPixelImage {
        let hosted = mountedLayers.filter { $0.isCurrent && !$0.view.isHidden }.map { mounted in
            (layer: mounted.view.hosted, frame: mounted.view.frame, opacity: Float(mounted.view.alphaValue))
        }
        guard !hosted.isEmpty else { return document }
        return LoomLayerRaster.composed(hosted, over: document, scale: scale) ?? document
    }

    private func place(_ mounted: LoomMountedLayer) {
        let element = mounted.element, frame = rect(of: element), layer = mounted.view.hosted
        mounted.view.frame = frame
        mounted.view.alphaValue = CGFloat(element.style.opacity)
        let motion = mounted.hosted as? LoomHostedMotionLayer
        if motion == nil { layer.frame = CGRect(origin: .zero, size: frame.size) }
        if let motion, mounted.size != frame.size { motion.resize(to: frame.size, curve: nil) }
        mounted.size = frame.size
        let scale = hostedScale
        layer.contentsScale = scale
        mounted.hosted.update(element, size: frame.size, scale: scale, space: LoomRasterSpace.sRGB, theme: theme)
    }
}
#endif
