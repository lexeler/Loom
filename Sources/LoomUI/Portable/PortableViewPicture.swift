#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

extension LoomHostView {
    func picture(in region: CGRect) -> LoomPixelImage? {
        guard let proxy = self as? LoomInteractionView, let document = proxy.host else { return LoomViewPicture.image(of: self, in: region) }
        return document.whileShown(proxy.elementId) { LoomViewPicture.image(of: document, in: region.offsetBy(dx: frame.minX, dy: frame.minY)) }
    }
}

extension LoomView {
    func capture(scale: CGFloat) -> LoomPixelImage? { LoomViewPicture.image(of: self, in: bounds, scale: scale) }
}

private extension LoomHostView {
    var isHeldFromCapture: Bool {
        guard !preventsCapture, let document = superview as? LoomView else { return preventsCapture }
        document.updateIfPending()
        return document.element(mounting: self).map { sequence(first: $0, next: \.parent).contains { $0.style.preventsCapture } } == true
    }
}

private extension LoomView {
    func whileShown<Result>(_ id: String, _ draw: () -> Result) -> Result {
        guard interactionHidden.contains(id), let element = element(id: id) else { return draw() }
        surface.conceal(element, false)
        defer { surface.conceal(element, true) }
        return draw()
    }
}

private struct LoomViewPicture {
    private var drawing: LoomPictureDrawing

    static func image(of view: LoomHostView, in region: CGRect, scale: CGFloat? = nil) -> LoomPixelImage? {
        let scale = scale ?? max(1, view.window?.backingScaleFactor ?? SimpleLayer.screenScale)
        guard LoomElementPicturePlan.fits(region.size, scale: scale), !sequence(first: view, next: \.superview).contains(where: \.isHeldFromCapture) else { return nil }
        var picture = LoomViewPicture(drawing: LoomPictureDrawing(size: region.size, scale: scale))
        picture.drawing.mirror(vertically: true)
        picture.draw(view, at: CGPoint(x: -region.minX, y: -region.minY), clip: CGRect(origin: .zero, size: region.size), opacity: 1)
        return picture.drawing.steps.isEmpty ? nil : picture.drawing.image()
    }

    private mutating func draw(_ view: LoomHostView, at shown: CGPoint, content: CGRect? = nil, size: CGSize? = nil, clip: CGRect, opacity: Double) {
        let own = CGRect(origin: shown, size: size ?? view.playedFrame.size).intersection(clip), origin = content.map { CGPoint(x: shown.x + $0.minX, y: shown.y + $0.minY) } ?? shown
        fill(own, view.shownColor, opacity)
        if let picture = view.paintedPicture { draw(picture.image, tint: picture.tint, in: picture.frame.offsetBy(dx: shown.x, dy: shown.y), clip: own, opacity) }
        if let document = view as? LoomView, document.paintsDocument, !own.isEmpty {
            document.updateIfPending()
            let visible = own.offsetBy(dx: -origin.x, dy: -origin.y)
            if let image = document.surface.picture(in: visible, scale: drawing.scale) {
                draw(image, in: own, opacity)
                for layer in document.contextPaintLayers(visible: visible) { draw(layer, at: origin, clip: own, opacity: opacity) }
            }
        }
        let inner = view.masksToBounds ? own : clip
        guard !inner.isEmpty else { return }
        if let view = view as? LoomLayerView, view.contentScale.width > 0, view.contentScale.height > 0 {
            let straight = drawing.transform, scaled = CGAffineTransform(scaleX: view.contentScale.width, y: view.contentScale.height).concatenating(CGAffineTransform(translationX: origin.x, y: origin.y))
            drawing.transform = scaled.concatenating(straight)
            draw(view.hosted, at: .zero, clip: inner.applying(scaled.inverted()), opacity: opacity)
            drawing.transform = straight
        }
        for child in view.paintedSubviews where !child.isHidden && !child.isHeldFromCapture {
            let place = child.shownFrame.offsetBy(dx: origin.x, dy: origin.y), center = CGPoint(x: place.midX, y: place.midY), straight = drawing.transform
            let shown = child.shownClips.viewport.map { inner.intersection($0.offsetBy(dx: origin.x, dy: origin.y)) } ?? inner
            if let turn = child.centerTurn { drawing.transform = turn.transform(around: center).concatenating(straight) }
            draw(child, at: place.origin, content: child.shownContent, size: child.shownContent == nil ? nil : place.size, clip: child.centerTurn?.undo(shown, around: center) ?? shown, opacity: opacity * child.shownOpacity)
            drawing.transform = straight
        }
        let still = content == nil ? view.shownContent?.origin ?? .zero : .zero
        for layer in view.paintedOverlays { draw(layer, at: CGPoint(x: shown.x - still.x, y: shown.y - still.y), clip: inner, opacity: opacity) }
    }

    private mutating func draw(_ layer: SimpleLayer, at origin: CGPoint, clip: CGRect, opacity: Double) {
        let area = LoomLayerRaster.area(layer, scale: drawing.scale, visible: clip.offsetBy(dx: -origin.x, dy: -origin.y))
        guard let flat = LoomLayerRaster.flattened(layer, area: area, scale: drawing.scale, forCapture: true) else { return }
        draw(flat.image, tint: nil, in: flat.frame.offsetBy(dx: origin.x, dy: origin.y), clip: clip, opacity)
    }

    private mutating func fill(_ rect: CGRect, _ color: LoomColor?, _ opacity: Double) {
        guard !rect.isEmpty, let color, color.alpha > 0, opacity > 0 else { return }
        drawing.fill(rect, LoomTheme.faded(color, to: color.alpha * CGFloat(opacity)))
    }

    private mutating func draw(_ image: LoomPixelImage, tint: LoomColor?, in frame: CGRect, clip: CGRect, _ opacity: Double) {
        let shown = frame.intersection(clip)
        guard !shown.isEmpty, opacity > 0 else { return }
        let across = CGFloat(image.width) / frame.width, down = CGFloat(image.height) / frame.height
        let part = CGRect(x: (shown.minX - frame.minX) * across, y: (shown.minY - frame.minY) * down, width: shown.width * across, height: shown.height * down)
            .integral.intersection(CGRect(origin: .zero, size: image.pixelSize))
        guard !part.isEmpty, let cut = part.size == image.pixelSize ? image : image.cropping(to: part) else { return }
        draw(tint.map { LoomImageTransform.tinted(cut, color: $0, space: LoomRasterSpace.sRGB) } ?? cut,
             in: CGRect(x: frame.minX + part.minX / across, y: frame.minY + part.minY / down, width: part.width / across, height: part.height / down), opacity)
    }

    private mutating func draw(_ image: LoomPixelImage, in rect: CGRect, _ opacity: Double) {
        drawing.isolated {
            $0.mirror(vertically: true, about: CGPoint(x: rect.midX, y: rect.midY))
            $0.draw(image, in: rect, opacity: CGFloat(opacity))
        }
    }
}
#endif
