#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

final class LoomMountedLayer {
    let element: Element
    private var source: String
    var size: CGSize?
    var posed = LoomPosedLayer()
    let hosted: LoomHostedLayer
    let motion: LoomHostedMotionLayer?
    let view: LoomLayerView
    private var shown = false
    private var playable: Bool?
    private var stopped = false
    var visibleSince = 0.0
    private var ownsSlot: Bool { view.hosted.hostedMount === self }
    var layer: SimpleLayer? { hosted.mountLayer as? SimpleLayer }
    var isCurrent: Bool { !stopped && ownsSlot && !reattached }
    var isPlayable: Bool { playable == true }

    init?(_ element: Element, _ hosted: LoomHostedLayer) {
        guard let layer = hosted.mountLayer as? SimpleLayer else { return nil }
        let previous = layer.superlayer?.hostedMount
        (self.element, source, self.hosted) = (element, element.style.image, hosted)
        motion = hosted as? LoomHostedMotionLayer
        view = previous?.view ?? LoomLayerView(SimpleLayer())
        view.hosted.hostedMount = self
        if layer.superlayer !== view.hosted { view.hosted.addSublayer(layer) }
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
        guard let mount = layer?.superlayer?.hostedMount else { return false }
        return mount !== self && mount.hosted === hosted
    }

    private func stop() {
        stopped = true
        if !reattached { setShown(false) }
        guard !reattached else { return }
        setPlayable(false)
        if !reattached { hosted.mount(in: nil) }
    }

    func unmount() {
        guard !stopped, ownsSlot else { return }
        stop()
        guard ownsSlot else { return }
        (view.superview as? LoomView ?? (view.superview as? LoomPresentationHost)?.owner)?.resetOpacity(of: view)
        view.removeFromSuperview()
        view.syncHost()
        guard ownsSlot else { return }
        view.hosted.hostedMount = nil
        for layer in view.hosted.sublayers ?? [] { layer.removeFromSuperlayer() }
    }
}

@_spi(LoomDesktop) public final class LoomMountedEmoji {
    fileprivate private(set) weak var element: Element?
    fileprivate let plane = LoomPlaneLayer.make()
    fileprivate let emoji = LoomInlineEmoji()
    fileprivate var turn = 0
    public var drawn: [Int: AnyObject] = [:]

    public var pictures: [(image: LoomPixelImage?, frame: CGRect)?] { emoji.layers.map { $0.isKnown ? $0.layer.inlinePicture : nil } }

    fileprivate init(_ element: Element, in view: LoomView) {
        self.element = element
        plane.keeper = view
        plane.shownIn = view.isShown ? view : nil
    }

    deinit { emoji.removeAll() }
}

private extension SimpleLayer {
    var inlinePicture: (image: LoomPixelImage?, frame: CGRect) {
        guard !isHidden, shownOpacity > 0 else { return (nil, frame) }
        let isPlain = shownOpacity == 1 && sublayers?.isEmpty != false && mask == nil && !needsFlattening && !masksToBounds && paintedFill == nil && borderWidth == 0
            && shownCornerRadius == 0 && contentsTint == nil && placedTransform.isIdentity
        if isPlain { return (paintedPicture?.image, paintedPicture?.frame.offsetBy(dx: shownFrame.minX, dy: shownFrame.minY) ?? frame) }
        let whole = flattened(scale: contentsScale, visible: frame)
        return (whole?.image, whole?.frame ?? frame)
    }
}

@_spi(LoomDesktop) extension LoomView {
    public func mountEmoji(_ items: [(rect: CGRect, id: String, spoiler: Bool)], of element: Element, at origin: CGPoint, tint: LoomColor?) -> LoomMountedEmoji {
        let id = ObjectIdentifier(element), known = mountedEmoji[id].flatMap { $0.element === element ? $0 : nil }
        let mounted = known ?? LoomMountedEmoji(element, in: self)
        mountedEmoji[id] = mounted
        mounted.turn = emojiTurn
        mounted.plane.contentsScale = themeScale
        mounted.plane.frame = rect(of: element)
        let pictures = theme.images.map { images in { LoomImageNames.isWatched($0) ? nil : images($0) } }
        if mounted.emoji.update(items, at: origin, in: mounted.plane, revealed: false, tint: tint ?? theme.color(element.effectiveForeground, default: "text"),
                                images: images, themed: pictures, host: self) { syncPlayback(of: mounted) }
        return mounted
    }

    public func keepEmoji(_ mounted: LoomMountedEmoji) { mounted.turn = emojiTurn }

    public func didDrawEmoji() {
        guard !mountedEmoji.isEmpty else { return }
        emojiTurn += 1
        for (id, mounted) in mountedEmoji where mounted.element == nil || emojiTurn - mounted.turn > Self.keptEmojiTurns { mountedEmoji[id] = nil }
        syncEmojiPlayback()
    }
}

extension LoomView {
    @_spi(LoomDesktop) public var hostedLayersInPlace: [(element: Element, view: LoomLayerView, visible: CGRect)] {
        mountedLayers.lazy.filter { $0.isCurrent && $0.view.superview === self }.map { ($0.element, $0.view, $0.posed.visible(in: self.bounds)) }
    }

    private static let keptEmojiTurns = 120

    private func syncEmojiPlayback() { mountedEmoji.values.forEach { syncPlayback(of: $0) } }

    private func syncPlayback(of mounted: LoomMountedEmoji) {
        guard mounted.emoji.hasMedia, let element = mounted.element else { return }
        let origin = rect(of: element).origin
        mounted.emoji.updatePlayback(visible: mounted.turn >= emojiTurn - 1 ? viewport(playing: element) : nil) { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }

    private func viewport(playing element: Element) -> CGRect? {
        guard playsHostedLayers, playbackActive else { return nil }
        if documentLayer != nil { return bounds }
        let viewport = visibleRect
        guard showsFrames(ignoringOcclusion: LoomFrameClock.assumeVisible), !viewport.isEmpty, !isInactiveForPause(element), LoomHostedPlayback.shows(element, in: viewport, rect: { rect(of: $0) }) else { return nil }
        return viewport
    }

    func unmountHostedLayers() {
        let previous = mountedLayers
        mountedLayers = []
        for mounted in previous { mounted.unmount() }
    }

    func mountHostedLayers(_ elements: [Element], factory: LoomHostedLayerFactory) {
        var kept = 0
        while kept < elements.count, kept < mountedLayers.count, mountedLayers[kept].reuse(for: elements[kept]) { kept += 1 }
        if kept != elements.count || kept != mountedLayers.count {
            replaceLayers(after: kept, with: elements.dropFirst(kept), factory: factory)
        }
        for mounted in mountedLayers where mounted.isCurrent { place(mounted) }
    }

    private func replaceLayers(after kept: Int, with elements: ArraySlice<Element>, factory: LoomHostedLayerFactory) {
        let previous = mountedLayers.dropFirst(kept)
        var displaced: [ObjectIdentifier: LoomMountedLayer] = [:]
        if !elements.isEmpty {
            displaced.reserveCapacity(previous.count)
            for mounted in previous where mounted.isCurrent { displaced[ObjectIdentifier(mounted.element)] = mounted }
        }
        var shown: [LoomMountedLayer] = []
        shown.reserveCapacity(kept + elements.count)
        shown.append(contentsOf: mountedLayers.prefix(kept))
        for element in elements {
            let id = ObjectIdentifier(element)
            if let known = displaced[id], known.reuse(for: element) {
                displaced[id] = nil
                shown.append(known)
                continue
            }
            guard let hosted = factory(element), let mounted = LoomMountedLayer(element, hosted), mounted.isCurrent else { continue }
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
        mountedLayers = shown
        if elements.isEmpty {
            for mounted in previous { mounted.unmount() }
        } else {
            for mounted in previous where !mounted.isCurrent || displaced[ObjectIdentifier(mounted.element)] === mounted { mounted.unmount() }
        }
    }

    @_spi(LoomDesktop) public var isShown: Bool { window != nil || documentLayer?.isInHierarchy == true }

    func syncHostedLayers() {
        for mounted in mountedLayers where mounted.isCurrent { mounted.view.syncHost() }
        for mounted in mountedEmoji.values { mounted.plane.shownIn = isShown ? self : nil }
        syncHostedPlayback()
    }

    func syncHostedPlayback() {
        syncEmojiPlayback()
        let viewport = visibleRect
        var starts = hostedPace.starts(in: viewport, at: LoomHostMotion.now())
        var waits = syncNativePlayback(in: viewport, &starts)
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
        let hosted = mountedLayers.filter { $0.isCurrent && !$0.view.isHidden && $0.view.superview === self }.map { mounted in
            (layer: mounted.view.hosted, frame: mounted.view.frame, scale: mounted.view.contentScale, opacity: Float(mounted.view.alphaValue))
        }
        guard !hosted.isEmpty else { return document }
        return LoomLayerRaster.composed(hosted, over: document, scale: scale) ?? document
    }

    private func canPlay(_ mounted: LoomMountedLayer, in viewport: CGRect) -> Bool {
        guard playsHostedLayers, playbackActive else { return false }
        if documentLayer != nil { return true }
        let element = mounted.element
        guard !mounted.view.isHidden, !mounted.view.hosted.isHidden, mounted.layer?.isHidden == false else { return false }
        if showsPresented(mounted.view) { return mounted.hosted.playsInBackgroundWindow || !isInactiveForPause(element) }
        guard showsFrames(ignoringOcclusion: LoomFrameClock.assumeVisible), !viewport.isEmpty, mounted.view.superview === self else { return false }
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

    func moveHostedLayers() {
        for mounted in mountedLayers where mounted.isCurrent {
            let posed = posedLayer(of: mounted.element)
            guard mounted.size == posed.size else {
                place(mounted)
                continue
            }
            move(mounted, to: posed)
        }
    }

    private func move(_ mounted: LoomMountedLayer, to posed: LoomPosedLayer) {
        let frame = posed.frame
        mounted.posed = posed
        mounted.view.contentScale = posed.scale
        if mounted.view.frame != frame { mounted.view.frame = frame }
        (mounted.view.viewport, mounted.view.roundedClips) = hostedClips(of: mounted.element, at: frame, roundsItself: false, inStrips: true)
    }

    private func place(_ mounted: LoomMountedLayer) {
        guard let layer = mounted.layer else { return }
        let element = mounted.element, posed = posedLayer(of: element), size = posed.size
        if house(mounted.view, of: element) { mounted.view.syncHost() }
        move(mounted, to: posed)
        followOpacity(mounted.view, of: element)
        let motion = mounted.motion
        mounted.view.hosted.frame = CGRect(origin: .zero, size: size)
        if motion == nil { layer.frame = CGRect(origin: .zero, size: size) }
        if let motion, mounted.size != size { motion.resize(to: size, curve: nil) }
        mounted.size = size
        let scale = themeScale
        (mounted.view.hosted.contentsScale, layer.contentsScale) = (scale, scale)
        mounted.hosted.update(element, size: size, scale: scale, space: LoomRasterSpace.sRGB, theme: theme)
    }
}
#endif
