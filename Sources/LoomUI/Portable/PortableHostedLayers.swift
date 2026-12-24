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

    init?(_ element: Element, _ hosted: LoomHostedLayer) {
        guard let layer = hosted.mountLayer as? SimpleLayer else { return nil }
        (self.element, source, self.hosted, view) = (element, element.style.image, hosted, LoomLayerView(layer))
    }
}

extension LoomView {
    func offersHostedLayer(_ element: Element) -> Bool {
        hostedLayers != nil && (hostedLayerFilter?(element) ?? true)
    }

    func rebuildHostedLayers() {
        for mounted in mountedLayers { unmount(mounted) }
        mountedLayers = []
        if committed { mountHostedLayers() }
    }

    func mountHostedLayers() {
        guard let hostedLayers else { return }
        var shown: [LoomMountedLayer] = []
        func visit(_ element: Element) {
            guard !element.style.hidden else { return }
            if element.kind == .media, offersHostedLayer(element) {
                let known = mountedLayers.first {
                    $0.element === element &&
                        LoomHostedLayersPlan.sourceChange(from: $0.source, to: element.style.image, isPlayback: $0.hosted is LoomHostedPlaybackLayer) != .replaces
                }
                known?.source = element.style.image
                if let mounted = known ?? hostedLayers(element).flatMap({ LoomMountedLayer(element, $0) }) {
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
        for mounted in mountedLayers where !shown.contains(where: { $0 === mounted }) { unmount(mounted) }
        mountedLayers = shown
        for mounted in shown { place(mounted) }
        syncHostedPlayback()
    }

    var isShown: Bool { window != nil || documentLayer?.isInHierarchy == true }

    func syncHostedLayers() {
        for mounted in mountedLayers { mounted.view.syncHost() }
        syncHostedPlayback()
    }

    func syncHostedPlayback() {
        for mounted in mountedLayers where mounted.hosted.playsMedia {
            mounted.hosted.setPlayable(playsHostedLayers && playbackActive && (isShown || documentLayer != nil) && !isInactiveForPause(mounted.element))
        }
    }

    private func place(_ mounted: LoomMountedLayer) {
        let element = mounted.element, frame = rect(of: element), layer = mounted.view.hosted
        mounted.view.frame = frame
        mounted.view.alphaValue = CGFloat(element.style.opacity)
        let motion = mounted.hosted as? LoomHostedMotionLayer
        if motion == nil { layer.frame = CGRect(origin: .zero, size: frame.size) }
        if let motion, mounted.size != frame.size { motion.resize(to: frame.size, curve: nil) }
        mounted.size = frame.size
        mounted.hosted.update(element, size: frame.size, scale: layer.contentsScale, space: LoomRasterSpace.sRGB, theme: theme)
        motion?.setShown(isShown)
    }

    private func unmount(_ mounted: LoomMountedLayer) {
        (mounted.hosted as? LoomHostedMotionLayer)?.setShown(false)
        mounted.hosted.setPlayable(false)
        mounted.hosted.mount(in: nil)
        mounted.view.removeFromSuperview()
    }
}
#endif
