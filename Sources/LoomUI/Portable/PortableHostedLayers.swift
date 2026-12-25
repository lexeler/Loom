#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

final class LoomMountedLayer {
    let element: Element
    private var source: String
    var size: CGSize?
    let hosted: LoomHostedLayer
    let motion: LoomHostedMotionLayer?
    let view: LoomLayerView
    private var shown = false
    private var playable: Bool?
    private var stopped = false
    var visibleSince = 0.0
    private var ownsLayer: Bool { view.hosted.hostedMount === self }
    var isCurrent: Bool { !stopped && ownsLayer }
    var isPlayable: Bool { playable == true }

    init?(_ element: Element, _ hosted: LoomHostedLayer) {
        guard let layer = hosted.mountLayer as? SimpleLayer else { return nil }
        let previous = layer.hostedMount
        (self.element, source, self.hosted) = (element, element.style.image, hosted)
        motion = hosted as? LoomHostedMotionLayer
        view = previous?.view ?? LoomLayerView(layer)
        layer.hostedMount = self
        if let previous {
            if previous.hosted === hosted { (shown, playable) = (previous.shown, previous.playable) }
            else { previous.stop() }
        }
    }

    func reuse(for element: Element) -> Bool {
        guard self.element === element, isCurrent else { return false }
        let next = element.style.image
        if source == next { return true }
        guard LoomHostedLayersPlan.sourceChange(from: source, to: next, isPlayback: hosted is LoomHostedPlaybackLayer) != .replaces else { return false }
        source = next
        return true
    }

    func setShown(_ value: Bool) {
        guard shown != value, let motion else { return }
        shown = value
        motion.setShown(value)
    }

    func setPlayable(_ value: Bool) {
        guard playable != value || (value && hosted.playbackVisibleAncestorID != nil) else { return }
        playable = value
        hosted.setPlayable(value)
    }

    private var reattached: Bool {
        guard let mount = view.hosted.hostedMount else { return false }
        return mount !== self && mount.hosted === hosted
    }

    private func stop() {
        stopped = true
        setShown(false)
        guard !reattached else { return }
        setPlayable(false)
        if !reattached { hosted.mount(in: nil) }
    }

    func unmount() {
        guard isCurrent else { return }
        stop()
        guard ownsLayer else { return }
        view.removeFromSuperview()
        view.syncHost()
        if ownsLayer { view.hosted.hostedMount = nil }
    }
}

extension LoomView {
    func offersHostedLayer(_ element: Element) -> Bool {
        hostedLayers != nil && (hostedLayerFilter?(element) ?? true)
    }

    func rebuildHostedLayers() {
        let previous = mountedLayers
        mountedLayers = []
        for mounted in previous { mounted.unmount() }
        if committed { mountHostedLayers() }
    }

    func mountHostedLayers() {
        defer { syncHostedPlayback() }
        guard let hostedLayers else { return }
        let previous = mountedLayers
        var ordered = previous[...]
        var displaced: [ObjectIdentifier: LoomMountedLayer] = [:]
        func reuse(_ element: Element) -> LoomMountedLayer? {
            if let first = ordered.first {
                if first.reuse(for: element) { return ordered.removeFirst() }
                displaced.reserveCapacity(ordered.count)
                for mounted in ordered where mounted.isCurrent { displaced[ObjectIdentifier(mounted.element)] = mounted }
                ordered = []
            }
            let id = ObjectIdentifier(element)
            guard let known = displaced[id], known.reuse(for: element) else { return nil }
            displaced[id] = nil
            return known
        }
        var shown: [LoomMountedLayer] = []
        shown.reserveCapacity(previous.count)
        func visit(_ element: Element) {
            guard !element.style.hidden else { return }
            if element.kind == .media, offersHostedLayer(element) {
                if let known = reuse(element) {
                    shown.append(known)
                } else if let hosted = hostedLayers(element), let mounted = LoomMountedLayer(element, hosted), mounted.isCurrent {
                    addSubview(mounted.view)
                    hosted.mount(in: self)
                    mounted.view.syncHost()
                    if mounted.isCurrent, let player = hosted as? LoomHostedPlaybackLayer {
                        player.onPlaybackEvent = { [weak self, weak mounted] event in
                            guard let self, let mounted, mounted.isCurrent, let action = mounted.element.style.onChange else { return }
                            self.runtime.perform(action: action, on: mounted.element, arguments: [event])
                        }
                    }
                    shown.append(mounted)
                }
            }
            for child in element.children where element.hostsChosenAlternative(child) { visit(child) }
        }
        visit(runtime.root)
        mountedLayers = shown
        for mounted in ordered { mounted.unmount() }
        if !displaced.isEmpty {
            for mounted in previous where displaced[ObjectIdentifier(mounted.element)] === mounted { mounted.unmount() }
        }
        for mounted in shown where mounted.isCurrent { place(mounted) }
    }

    var isShown: Bool { window != nil || documentLayer?.isInHierarchy == true }

    func syncHostedLayers() {
        for mounted in mountedLayers where mounted.isCurrent { mounted.view.syncHost() }
        syncHostedPlayback()
    }

    func syncHostedPlayback() {
        syncNativePlayback()
        let viewport = visibleRect
        var starts = hostedPace.starts(in: viewport, at: LoomHostMotion.now()), waits = false
        for mounted in mountedLayers where mounted.isCurrent {
            mounted.setShown(documentLayer != nil ? playsHostedLayers : isShown)
            if mounted.isCurrent, mounted.hosted.playsMedia {
                let plays = canPlay(mounted, in: viewport), admitted = plays && admits(mounted, &starts, in: viewport)
                if !plays { mounted.visibleSince = 0 }
                mounted.setPlayable(admitted)
                if plays, !admitted { waits = true }
            }
        }
        if waits { retryHostedStarts() }
    }

    func rescaleHostedLayers() {
        let scale = themeScale
        for mounted in mountedLayers where mounted.isCurrent && mounted.view.hosted.contentsScale != scale { place(mounted) }
    }

    func drawingHostedLayers(over document: LoomPixelImage, scale: CGFloat) -> LoomPixelImage {
        let hosted = mountedLayers.filter { $0.isCurrent && !$0.view.isHidden }.map { mounted in
            (layer: mounted.view.hosted, frame: mounted.view.frame, opacity: Float(mounted.view.alphaValue))
        }
        guard !hosted.isEmpty else { return document }
        return LoomLayerRaster.composed(hosted, over: document, scale: scale) ?? document
    }

    private func canPlay(_ mounted: LoomMountedLayer, in viewport: CGRect) -> Bool {
        guard playsHostedLayers, playbackActive else { return false }
        if documentLayer != nil { return true }
        guard window?.isVisible == true, !viewport.isEmpty, mounted.view.superview === self,
              !mounted.view.isHidden, !mounted.view.hosted.isHidden else { return false }
        let element = mounted.element
        if let id = mounted.hosted.playbackVisibleAncestorID {
            var anchor = element.parent
            while let parent = anchor, parent.style.id != id { anchor = parent.parent }
            guard let anchor else { return false }
            return LoomHostedPlayback.shows(anchor, in: viewport) { rect(of: $0) }
        }
        guard mounted.view.frame.intersects(viewport),
              mounted.hosted.playsInBackgroundWindow || !isInactiveForPause(element) else { return false }
        return LoomHostedPlayback.shows(element, in: viewport) { $0 === element ? mounted.view.frame : rect(of: $0) }
    }

    private func place(_ mounted: LoomMountedLayer) {
        let element = mounted.element, frame = rect(of: element), layer = mounted.view.hosted
        if mounted.view.frame != frame { mounted.view.frame = frame }
        let opacity = CGFloat(element.style.opacity)
        if mounted.view.alphaValue != opacity || mounted.view.isFading { mounted.view.alphaValue = opacity }
        let motion = mounted.motion
        if motion == nil { layer.frame = CGRect(origin: .zero, size: frame.size) }
        if let motion, mounted.size != frame.size { motion.resize(to: frame.size, curve: nil) }
        mounted.size = frame.size
        let scale = themeScale
        layer.contentsScale = scale
        mounted.hosted.update(element, size: frame.size, scale: scale, space: LoomRasterSpace.sRGB, theme: theme)
    }
}
#endif
