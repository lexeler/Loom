#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomLayoutPlans
import LoomNavigation

final class LoomModalBubble: LoomDocumentModalMorphing {
    private let request: LoomDocumentModal.MorphRequest
    private let player: ModalMorphPlayer
    private let content: LoomHostView
    private let bubble = LoomNativeContainerView(nil, takesHits: true)
    private let lens = LoomHostView(frame: .zero)
    private let picture = SimpleLayer()
    private let shadow: LoomView
    private let border: LoomView?
    private let landingPlace: CGPoint?

    init?(_ request: LoomDocumentModal.MorphRequest) {
        let host = request.host, live = request.liveControl
        let style = ModalMorphStyle(cornerRadius: request.cornerRadius, controlCornerRadius: request.controlCornerRadius, controlCorners: request.controlCorners,
                                    borderWidth: request.borderWidth, backgroundAlpha: request.background?.alpha, hasControl: request.image != nil)
        let viewport = live.map { host.convert($0.host.viewport ?? $0.host.bounds, from: $0.host) }
        guard let player = ModalMorphPlayer(opening: request.opening, control: request.control, modal: request.modal, startingFrame: request.startingFrame, contentSize: request.liveContent.frame.size,
                                            style: style, landingViewport: viewport, reducesMotion: LoomDocumentModal.host.reduceMotion()) else { return nil }
        (self.request, self.player, content, landingPlace) = (request, player, request.liveContent, live?.layer.position)
        shadow = Self.box(over: host)
        border = request.borderWidth > 0 ? Self.box(over: host) : nil
        lens.isEventLess = true
        (picture.contents, picture.cornerRadius, picture.maskedCorners, picture.masksToBounds) = (request.image, request.controlCornerRadius, request.controlCorners, true)
        for view in views { host.addSubview(view) }
        bubble.addSubview(lens)
        bubble.addSubview(LoomLayerView(picture))
        lens.takeSubview(content)
        content.frame = CGRect(origin: .zero, size: content.frame.size)
        live?.layer.isHidden = false
        player.play(in: host, show: show, finish: finish, completion: request.completion)
    }

    private var views: [LoomHostView] { [shadow, bubble] + (border.map { [$0] } ?? []) }
    var isOpening: Bool { player.isOpening }
    var presentedOpeningFrame: CGRect? { player.presentedOpeningFrame }
    func cancel() { player.cancel() }

    func retarget(to modal: CGRect, contentSize: CGSize) {
        if player.retarget(to: modal, contentSize: contentSize) { content.frame.size = contentSize }
    }

    private static func box(over host: LoomHostView) -> LoomView {
        let view = LoomView(document: LoomPlans.morph, frame: host.bounds, trust: .app)
        (view.backgroundToken, view.autoresizingMask, view.acceptsFocus, view.userInteractionEnabled) = ("clear", [.width, .height], false, false)
        return view
    }

    private func show(_ frame: ModalMorphFrame) {
        bubble.frame = frame.rect
        bubble.cornerRadius = frame.radius
        let corners = [frame.radii.bottomLeft, frame.radii.bottomRight, frame.radii.topLeft, frame.radii.topRight]
        bubble.maskedCorners = (corners.min() ?? 0) * 2 < frame.radius ? request.controlCorners : .all
        bubble.backgroundColor = request.background.flatMap { $0.copy(alpha: $0.alpha * frame.backgroundOpacity) } ?? .clear
        let size = player.contentSize, scale = CGSize(width: frame.contentScale, height: frame.contentScale)
        lens.frame = CGRect(x: frame.contentPosition.x - size.width / 2, y: frame.contentPosition.y - size.height / 2, width: size.width, height: size.height)
        lens.pose = { LoomHostViewPose(opacity: nil, offset: .zero, scale: scale) }
        lens.alphaValue = frame.contentOpacity
        (picture.bounds, picture.position, picture.opacity) = (frame.controlBounds, frame.controlPosition, Float(frame.controlOpacity))
        draw(frame, corners, in: shadow, shadow: frame.shadowOpacity, line: 0)
        if let border { draw(frame, corners, in: border, shadow: 0, line: frame.borderWidth) }
        if let layer = request.liveControl?.layer, let landingPlace, let offset = frame.landingOffset {
            layer.position = CGPoint(x: landingPlace.x + offset.x, y: landingPlace.y + offset.y)
        }
    }

    private func draw(_ frame: ModalMorphFrame, _ corners: [CGFloat], in box: LoomView, shadow: CGFloat, line: CGFloat) {
        box.runtime.set("look", .record([
            "rect": LoomDocumentModal.rectValue(frame.rect), "corners": .list(corners.map { .double($0) }), "ink": .string(request.borderColor?.documentText ?? "clear"),
            "line": .double(line), "blur": .double(ModalMorphPlayer.shadowRadius), "shadow": .double(shadow),
        ]))
        box.updateNow()
    }

    private func finish(removesBubble: Bool) {
        if let landingPlace { request.liveControl?.layer.position = landingPlace }
        request.restore(content)
        if removesBubble { views.forEach { $0.removeFromSuperview() } }
    }
}

private extension LoomColor {
    var documentText: String? {
        LoomTheme.srgbComponents(self).map { parts in "#" + parts.map { String(Int(min(1, max(0, $0)) * 255 + 0.5) + 256, radix: 16).dropFirst() }.joined() }
    }
}
#endif
