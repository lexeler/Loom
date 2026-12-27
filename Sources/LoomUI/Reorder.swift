import LoomCore
import LoomCoreAnimationCA

final class LoomLift {
    let host: LoomRaisedView
    var plate: CALayer { host.content }
    let content = CALayer()
    let shape = CAShapeLayer()

    init(host: LoomRaisedView) {
        self.host = host
        let still: [String: CAAction] = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull(), "backgroundColor": NSNull(), "path": NSNull(), "mask": NSNull()]
        plate.anchorPoint = .zero
        plate.actions = still
        content.anchorPoint = .zero
        content.actions = still
        shape.anchorPoint = .zero
        shape.actions = still
        plate.addSublayer(content)
        plate.mask = shape
    }

    func move(to target: CGPoint, curve: LoomCurve?, key: String) {
        let offset = ReorderLiftMath.displacement(from: plate.position, to: target)
        guard offset != .zero else { return }
        plate.position = target
        let animation = curve?.animation(keyPath: "position", from: NSValue(point: offset), to: NSValue(point: .zero), additive: true)
        if let animation { plate.add(animation, forKey: key) }
        for view in host.subviews {
            view.setFrameOrigin(ReorderLiftMath.shiftedOrigin(view.frame.origin, by: offset))
            if let animation {
                if view.layer == nil { view.wantsLayer = true }
                view.layer?.add(animation, forKey: key)
            }
        }
    }

    var plateFrame: CGRect {
        get { plate.frame }
        set {
            if plate.frame != newValue { plate.frame = newValue }
            let inner = CGRect(origin: .zero, size: newValue.size)
            if content.frame != inner { content.frame = inner }
            if shape.frame != inner { shape.frame = inner }
        }
    }

}

final class LoomReorder: RowDrag {
    var sliding = false
    var lift: LoomLift?
    var gap: CALayer?
    var plate: Plate<CGColor>?

    var hole: Int { drag.hole }
    var landing: Bool { drag.isLanding }
}

extension LoomView {
    public var isReordering: Bool { reorder != nil }

    func reorderItem(at p: CGPoint) -> (loop: Element, row: Element)? {
        RowDrag.row(isInteractive: isInteractive) { hit(runtime.root, p, $0)?.0 }
    }

    func moveRange(_ fe: Element, around index: Int) -> ClosedRange<Int>? { fe.movableRange(around: index) }

    func slotRect(_ group: Element) -> CGRect? {
        ReorderLiftMath.unionSlotRect(group.layoutChildren.map(frameInRoot))
    }

    func reorderMouseDown(_ p: CGPoint) {
        reorder?.cancelHold?()
        reorder = nil
        guard let (loop, row) = reorderItem(at: p), let rect = slotRect(row), let r = LoomReorder(loop, row, in: runtime, down: p, slot: rect) else { return }
        reorder = r
        guard r.drag.hold else { return }
        let item = DispatchWorkItem { [weak self, weak r] in
            guard let self, let r, self.reorder === r, !r.drag.isActive else { return }
            guard r.drag.finishHold(), self.beginReorder(r) else {
                self.reorder = nil
                return
            }
            self.cancelPressForReorder()
        }
        r.cancelHold = item.cancel
        LoomView.scheduleLongPressWork(LoomView.longPressDelay, item)
    }

    func reorderMouseDragged(_ p: CGPoint) -> Bool {
        guard let r = reorder, !r.landing else { return false }
        if !r.drag.isActive {
            guard r.drag.startsLift(at: p) else { return false }
            guard beginReorder(r) else {
                reorder = nil
                return false
            }
            return true
        }
        carryReorder(r, to: p, isResting: false)
        return true
    }

    private func carryReorder(_ r: LoomReorder, to p: CGPoint, isResting: Bool) {
        autoscrollReorder(r, p, isResting: isResting)
        followReorder(r, p)
        updateHole(r, p)
    }

    func reorderMouseUp() -> Bool {
        guard let r = reorder else { return false }
        guard r.drag.phase == .dragging else {
            if !r.drag.isActive {
                r.cancelHold?()
                reorder = nil
            }
            return r.landing
        }
        dropReorder(r)
        return true
    }

    private func beginReorder(_ r: LoomReorder) -> Bool {
        guard let rect = slotRect(r.row), r.lift(at: rect.origin) else { return false }
        drawForItself(r.row)
        let lift = LoomLift(host: raisedLayerHost(forLift: true))
        lift.plateFrame = rect
        r.lift = lift
        addSubview(lift.host)
        renderer.lifted = r.row
        renderer.liftHost = lift.content
        LoomPresentationPlan.markForRender(r.row)
        updateForReorder(animation: 0, curve: nil)
        installDragEscape()
        return true
    }

    private func placeLiftedNatives(_ r: LoomReorder) {
        guard let lift = r.lift else { return }
        r.row.forEachDescendant { d in
            guard let control = nativeControl(for: d), let l = d.renderObject as? CALayer, l.superlayer != nil else { return }
            let v = control.view
            if v.superview !== lift.host { lift.host.addSubview(v) }
            let frame = control.frame(for: l.convert(l.bounds, to: lift.host.layer))
            if v.frame != frame { v.frame = frame }
        }
    }

    private func contentOrigin(_ container: Element) -> CGPoint {
        var o = frameInRoot(container).origin
        if container.kind.isScroll {
            o.x -= container.scrollOffset.x
            o.y -= container.scrollOffset.y
        }
        return o
    }

    private func followReorder(_ r: LoomReorder, _ p: CGPoint) {
        guard let lift = r.lift else { return }
        let horizontal = r.drag.horizontal
        let contentStart = r.drag.grid ? nil : r.scroll.map { s in
            horizontal ? frameInRoot(s).minX - s.scrollOffset.x : frameInRoot(s).minY - s.scrollOffset.y
        }
        let target = r.drag.position(at: p, from: lift.plate.position, contentStart: contentStart)
        guard target != lift.plate.position else { return }
        lift.move(to: target, curve: r.drag.springsToPointer() ? RowDrag.followCurve : nil, key: "loom.reorder.follow")
    }

    private func autoscrollReorder(_ r: LoomReorder, _ p: CGPoint, isResting: Bool) {
        guard let s = r.scroll else { return }
        let distance = r.autoscroll(at: p, in: frameInRoot(s), isResting: isResting), start = s.scrollPosition
        guard distance != 0 else { return }
        if r.drag.horizontal { scroll(s, byX: distance) } else { scroll(s, by: distance) }
        if s.scrollPosition != start { r.scrollOn { [weak self, weak r] in if let self, let r, self.reorder === r { self.carryReorder(r, to: p, isResting: true) } } }
    }

    private func updateHole(_ r: LoomReorder, _ p: CGPoint) {
        let origin = contentOrigin(r.container)
        guard let index = r.hole(at: CGPoint(x: p.x - origin.x, y: p.y - origin.y)), r.moveHole(to: index) else { return }
        r.sliding = true
        updateForReorder(animation: r.slideCurve.duration, curve: r.slideCurve)
        r.sliding = false
        guard let slot = slotRect(r.row) else { return }
        styleLift(r, slot: slot, animated: true)
        placeGap(r, slot: slot, animated: true)
    }

    private func dropReorder(_ r: LoomReorder) {
        guard let lift = r.lift, let dest = slotRect(r.row) else {
            cancelReorder(revert: false)
            return
        }
        r.land()
        LoomLayerTransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak r] in
            guard let self = self, let r = r, self.reorder === r else { return }
            self.landReorder(r, emit: true)
        }
        lift.move(to: dest.origin, curve: r.slideCurve, key: "loom.reorder.drop")
        LoomLayerTransaction.commit()
    }

    func landReorder(_ r: LoomReorder, emit: Bool) {
        reorder = nil
        removeDragEscape()
        renderer.lifted = nil
        renderer.liftHost = nil
        LoomLayerTransaction.begin(animated: false)
        r.gap?.removeFromSuperlayer()
        r.gap = nil
        if let lift = r.lift {
            for v in lift.host.subviews {
                v.layer?.removeAnimation(forKey: "loom.reorder.follow")
                v.layer?.removeAnimation(forKey: "loom.reorder.drop")
                let f = convert(v.frame, from: lift.host)
                addSubview(v, positioned: .below, relativeTo: lift.host)
                v.frame = f
            }
        }
        LoomPresentationPlan.markForRender(r.row)
        LoomLayerTransaction.commit()
        updateForReorder(animation: 0, curve: nil)
        r.lift?.host.removeFromSuperview()
        r.lift = nil
        r.finish(emit: emit)
    }

    func cancelReorder(revert: Bool) {
        guard let r = reorder else { return }
        guard r.drag.isActive else {
            r.cancelHold?()
            reorder = nil
            return
        }
        r.lift?.plate.removeAllAnimations()
        if revert, r.drag.hasMoved { _ = r.moveHole(to: r.drag.from) }
        landReorder(r, emit: false)
    }

    func syncReorder() {
        guard let r = reorder else { return }
        let fate = r.fate(isBusy: isBusy(r.row))
        guard fate == .goesOn else { return cancelReorder(revert: fate == .reverts) }
        guard r.drag.isActive else { return }
        if let lift = r.lift, lift.host.frame != bounds { lift.host.frame = bounds }
        placeLiftedNatives(r)
        guard !r.sliding, let slot = slotRect(r.row) else { return }
        r.plate = r.plate(otherwise: theme.color(nil, default: "background")) { theme.colorOrNil($0) }
        styleLift(r, slot: slot, animated: false)
        placeGap(r, slot: slot, animated: false)
    }

    private func styleLift(_ r: LoomReorder, slot: CGRect, animated: Bool) {
        guard let lift = r.lift else { return }
        let plate = lift.plate
        if plate.backgroundColor != r.plate?.color { plate.backgroundColor = r.plate?.color }
        let card = r.plate == nil ? nil : r.roundedCard
        let path = card.map { card in
            let frame = frameInRoot(card).offsetBy(dx: -slot.minX, dy: -slot.minY), radius = min(card.style.cornerRadius, frame.width / 2, frame.height / 2)
            return CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        } ?? CGPath(rect: plate.bounds, transform: nil)
        guard lift.shape.path != path else { return }
        if animated, let old = lift.shape.presentation()?.path ?? lift.shape.path {
            lift.shape.add(RowDrag.cornersCurve.animation(keyPath: "path", from: old, to: path), forKey: "loom.reorder.corners")
        }
        lift.shape.path = path
    }

    private func placeGap(_ r: LoomReorder, slot: CGRect, animated: Bool) {
        guard let (card, color) = r.plate?.gap, let host = card.renderObject as? CALayer else {
            r.gap?.removeFromSuperlayer()
            r.gap = nil
            return
        }
        let gap: CALayer
        if let g = r.gap, g.superlayer === host {
            gap = g
        } else {
            r.gap?.removeFromSuperlayer()
            gap = CALayer()
            gap.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull()]
            gap.anchorPoint = .zero
            host.insertSublayer(gap, at: 0)
            r.gap = gap
            renderer.reorderGap = gap
        }
        if gap.backgroundColor != color { gap.backgroundColor = color }
        let frame = host.convert(slot, from: content)
        let old = gap.frame
        guard old != frame else { return }
        gap.frame = frame
        if animated, old.size == frame.size {
            renderer.slideAdditively(gap, from: old.origin, to: frame.origin, curve: r.slideCurve)
        }
    }

    func accessibilityMove(_ e: Element, by offset: Int) -> Bool {
        guard reorder == nil, runtime.moveRow(of: e, by: offset, shown: { updateForReorder(animation: 0, curve: nil) }) else { return false }
        postLayoutChange()
        return true
    }
}
