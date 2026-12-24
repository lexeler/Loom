import LoomCore
import LoomCoreAnimationCA
import QuartzCore

public final class LoomElementBacking {
    private struct Part {
        weak var element: Element?
        let layer: LoomHostLayer
    }

    private weak var view: LoomView?
    private weak var element: Element?
    private let layer: LoomHostLayer?
    private let parts: [Part]
    private let hosted: [CALayer]
    private let key = "loom.elementBacking." + UUID().uuidString
    private var isHidden = false

    public init(_ element: Element, in view: LoomView, withHosted: Bool = false) {
        var parts: [Part] = []
        func collect(_ element: Element) {
            if let layer = element.renderObject as? LoomHostLayer {
                parts.append(Part(element: element, layer: layer))
            } else {
                for child in element.children where element.hostsChosenAlternative(child) && !child.style.hidden { collect(child) }
            }
        }
        collect(element)
        var hosted = withHosted ? LoomRowMotion.nativeLayers(in: element, view: view, rowLayers: LoomRowMotion.renderLayers(in: element)) : []
        if withHosted, element.kind == .media, let own = view.nativeView(for: element)?.layer, own.superlayer != nil, !hosted.contains(where: { $0 === own }) { hosted.append(own) }
        self.hosted = hosted
        (self.view, self.element, self.parts, layer) = (view, element, parts, element.renderObject as? LoomHostLayer)
    }

    deinit { show() }

    public var isAttached: Bool {
        guard let view, let element, element.renderObject === layer, !parts.isEmpty else { return false }
        return parts.allSatisfy { part in
            guard let content = part.element, content.renderObject === part.layer, content.rendered,
                  sequence(first: content, next: \.parent).contains(where: { $0 === element }) else { return false }
            return sequence(first: part.layer.appKitLayer, next: { $0?.superlayer }).contains { $0 === view.contentLayer }
        }
    }

    public func picture(scale: CGFloat? = nil) -> LoomPixelImage? {
        guard let view, let element else { return nil }
        let frame = view.renderedFrame(element), own = layer?.appKitLayer, bounds = layer?.bounds ?? CGRect(origin: .zero, size: frame.size)
        let scale = scale ?? max(1, view.window?.backingScaleFactor ?? parts.first?.layer.appKitLayer?.contentsScale ?? 1)
        guard LoomElementPicturePlan.fits(bounds.size, scale: scale) else { return nil }
        if let own {
            let flipped = own.contentsAreFlipped() || own.isGeometryFlipped || own.superlayer?.contentsAreFlipped() == true
            return LoomRaster.image(in: bounds, scale: scale, flipped: flipped) { own.render(in: $0) }
        }
        let shown = parts.compactMap { part in part.element.map { (part.layer, view.renderedFrame($0)) } }
        guard shown.count == parts.count else { return nil }
        return LoomRaster.image(in: frame, scale: scale) { context in
            for (layer, child) in shown {
                context.saveGState()
                context.translateBy(x: child.minX - layer.bounds.minX, y: child.minY - layer.bounds.minY)
                layer.appKitLayer?.render(in: context)
                context.restoreGState()
            }
        }
    }

    private var layers: [CALayer] { parts.compactMap(\.layer.appKitLayer) + hosted }

    public func displayed(in frame: CGRect) -> (frame: CGRect, image: LoomPixelImage)? {
        let layers = layers
        guard let view, let window = view.window, let root = view.layer, let reference = layers.first(where: { LoomLayerSnapshot.opacity(of: $0, relativeTo: root) > 0 }) else { return nil }
        let model = reference.convert(reference.bounds, to: root), shown = LoomLayerSnapshot.frame(of: reference, relativeTo: root)
        let area = frame.offsetBy(dx: shown.minX - model.minX, dy: shown.minY - model.minY).intersection(view.bounds.intersection(view.visibleRect))
        return LoomLayerSnapshot.image(of: layers, in: area, relativeTo: root, scale: window.backingScaleFactor).map { (area, $0) }
    }

    public func hide(for seconds: TimeInterval? = nil) {
        guard !isHidden else { return }
        LoomLayerConceal.hide(layers, key: key, safety: seconds)
        isHidden = true
    }

    public func show() {
        guard isHidden else { return }
        LoomLayerConceal.show(layers, key: key)
        isHidden = false
    }
}
