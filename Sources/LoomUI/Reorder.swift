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

    func move(to target: CGPoint, animation: CABasicAnimation?, key: String) {
        let offset = ReorderLiftMath.displacement(from: plate.position, to: target)
        guard offset != .zero else { return }
        plate.position = target
        if let animation {
            animation.fromValue = NSValue(point: offset)
            animation.toValue = NSValue(point: .zero)
            animation.isAdditive = true
            plate.add(animation, forKey: key)
        }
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
    var holding: DispatchWorkItem?
    var sliding = false
    var lift: LoomLift?
    var gap: CALayer?
    weak var cardHost: CALayer?
    weak var clip: Element?
    var liftColor: CGColor?
    var gapColor: CGColor?
    var shape: ReorderLiftShape?

    var hole: Int { drag.hole }
    var landing: Bool { drag.isLanding }
    var slide: LoomCurve { ReorderLiftMath.slideCurve(hold: drag.hold) == .strip ? LoomView.stripSlide : LoomView.reorderSlide }
}

extension LoomView {
    public var isReordering: Bool { reorder != nil }

    static let reorderSlide = LoomCurve(kind: .timing("default"), duration: LoomReorderRuntimePlan.slideDuration, delay: 0)
    static let reorderDrop = LoomReorderRuntimePlan.dropDuration
    static let reorderCorners = LoomReorderRuntimePlan.cornersDuration
    static let stripSlide = LoomCurve(kind: .timing("easeOut"), duration: LoomReorderRuntimePlan.stripSlideDuration, delay: 0)

    func reorderItem(at p: CGPoint) -> (forEach: Element, group: Element)? {
        guard let (e, _) = hit(runtime.root, p, { _ in true }) else { return nil }
        if let (control, _) = hit(runtime.root, p, isInteractive), ReorderLiftMath.isNonReorderableControl(control.kind) { return nil }
        return reorderItem(containing: e)
    }

    func reorderItem(containing e: Element) -> (forEach: Element, group: Element)? {
        e.reorderableRow.map { (forEach: $0.loop, group: $0.row) }
    }

    func reorderIndex(_ fe: Element, _ group: Element) -> Int? { fe.reorderIndex(of: group) }

    func moveRange(_ fe: Element, around index: Int) -> ClosedRange<Int>? { fe.movableRange(around: index) }

    func slotRect(_ group: Element) -> CGRect? {
        ReorderLiftMath.unionSlotRect(group.layoutChildren.map(frameInRoot))
    }

    static func lineIsHorizontal(_ container: Element) -> Bool { container.rowLineIsHorizontal }

    func reorderMouseDown(_ p: CGPoint) {
        reorder?.holding?.cancel()
        reorder = nil
        guard let (loop, row) = reorderItem(at: p), let rect = slotRect(row), let r = LoomReorder(loop, row, in: runtime, down: p, slot: rect) else { return }
        reorder = r
        guard r.drag.hold else { return }
        let item = DispatchWorkItem { [weak self, weak r] in
            guard let self, let r, self.reorder === r, LoomReorderRuntimePlan.shouldStartLift(isDragging: r.drag.isActive, isLanding: r.landing) else { return }
            r.holding = nil
            guard r.drag.finishHold(), self.beginReorder(r) else {
                self.reorder = nil
                return
            }
            self.cancelPressForReorder()
        }
        r.holding = item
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
        autoscrollReorder(r, p)
        followReorder(r, p)
        updateHole(r, p)
        return true
    }

    func reorderMouseUp() -> Bool {
        guard let r = reorder else { return false }
        guard r.drag.phase == .dragging else {
            if !r.drag.isActive {
                r.holding?.cancel()
                reorder = nil
            }
            return r.landing
        }
        dropReorder(r)
        return true
    }

    private func beginReorder(_ r: LoomReorder) -> Bool {
        guard let rect = slotRect(r.row), r.lift(at: rect.origin) else { return false }
        let lift = LoomLift(host: raisedLayerHost(forLift: true))
        lift.plateFrame = rect
        r.lift = lift
        addSubview(lift.host)
        renderer.lifted = r.row
        renderer.liftHost = lift.content
        touch(r.row)
        updateForReorder(animation: 0, curve: nil)
        return true
    }

    private func touch(_ group: Element) {
        group.touched = true
        group.forEachDescendant { $0.touched = true }
        var p = group.parent
        while let x = p { x.touched = true; p = x.parent }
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

    private func scrollAncestor(_ e: Element, horizontal: Bool = false) -> Element? {
        var p: Element? = e
        while let x = p {
            if x.kind == (horizontal ? .hscroll : .scroll) { return x }
            p = x.parent
        }
        return nil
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
        let contentStart = r.drag.grid ? nil : scrollAncestor(r.container, horizontal: horizontal).map { s in
            horizontal ? frameInRoot(s).minX - s.scrollOffset.x : frameInRoot(s).minY - s.scrollOffset.y
        }
        let target = r.drag.position(at: p, from: lift.plate.position, contentStart: contentStart)
        guard target != lift.plate.position else { return }
        var spring: CASpringAnimation?
        if r.drag.springsToPointer() {
            let a = CASpringAnimation(keyPath: "position")
            a.mass = 3
            a.stiffness = 1000
            a.damping = 500
            a.duration = 0.5
            a.speed = Float(0.5 / 0.2)
            a.timingFunction = CAMediaTimingFunction(name: .linear)
            spring = a
        }
        lift.move(to: target, animation: spring, key: "loom.reorder.follow")
    }

    private func autoscrollReorder(_ r: LoomReorder, _ p: CGPoint) {
        guard let s = scrollAncestor(r.container, horizontal: r.drag.horizontal) else { return }
        let distance = r.drag.autoscroll(at: p, in: frameInRoot(s))
        guard distance != 0 else { return }
        if r.drag.horizontal { scroll(s, byX: distance) } else { scroll(s, by: distance) }
    }

    private func updateHole(_ r: LoomReorder, _ p: CGPoint) {
        let origin = contentOrigin(r.container)
        guard let index = r.hole(at: CGPoint(x: p.x - origin.x, y: p.y - origin.y)), r.moveHole(to: index) else { return }
        r.sliding = true
        updateForReorder(animation: r.slide.duration, curve: r.slide)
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
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak r] in
            guard let self = self, let r = r, self.reorder === r else { return }
            self.landReorder(r, emit: true)
        }
        let curve = ReorderLiftMath.slideCurve(hold: r.drag.hold)
        let a = CABasicAnimation(keyPath: "position")
        a.duration = curve == .strip ? LoomView.stripSlide.duration : LoomView.reorderDrop
        a.timingFunction = CAMediaTimingFunction(name: curve == .strip ? .easeOut : .default)
        lift.move(to: dest.origin, animation: a, key: "loom.reorder.drop")
        CATransaction.commit()
    }

    func landReorder(_ r: LoomReorder, emit: Bool) {
        reorder = nil
        renderer.lifted = nil
        renderer.liftHost = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
        touch(r.row)
        CATransaction.commit()
        updateForReorder(animation: 0, curve: nil)
        r.lift?.host.removeFromSuperview()
        r.lift = nil
        r.finish(emit: emit)
    }

    func cancelReorder(revert: Bool) {
        guard let r = reorder else { return }
        guard r.drag.isActive else {
            r.holding?.cancel()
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
        refreshLiftStyle(r)
        styleLift(r, slot: slot, animated: false)
        placeGap(r, slot: slot, animated: false)
    }

    private func background(of e: Element?) -> (Element, CGColor)? {
        var p = e
        while let x = p {
            if let c = theme.colorOrNil(x.style.background) { return (x, c) }
            p = x.parent
        }
        return nil
    }

    private func clipAncestor(_ e: Element?) -> Element? {
        var p = e
        while let x = p {
            if x.style.clip && x.style.cornerRadius > 0 { return x }
            p = x.parent
        }
        return nil
    }

    private func refreshLiftStyle(_ r: LoomReorder) {
        if r.drag.hold || r.drag.horizontal {
            r.liftColor = nil
            r.cardHost = nil
            r.gapColor = nil
            r.clip = nil
            r.shape = nil
            return
        }
        r.liftColor = background(of: r.container)?.1 ?? theme.color(nil, default: "background")
        if let (card, _) = background(of: r.container), let host = card.renderObject as? CALayer {
            r.cardHost = host
            r.gapColor = background(of: card.parent)?.1 ?? theme.color(nil, default: "background")
        } else {
            r.cardHost = nil
            r.gapColor = nil
        }
        r.clip = clipAncestor(r.container)
        r.shape = nil
    }

    private func styleLift(_ r: LoomReorder, slot: CGRect, animated: Bool) {
        guard let lift = r.lift else { return }
        let plate = lift.plate
        if plate.backgroundColor != r.liftColor { plate.backgroundColor = r.liftColor }
        let shape = ReorderLiftShape(slot: slot, card: r.clip.map(frameInRoot), cornerRadius: r.clip?.style.cornerRadius ?? 0)
        if r.shape == shape, lift.shape.path != nil { return }
        r.shape = shape
        let path = shape.card.map { CGPath(roundedRect: $0, cornerWidth: shape.radius, cornerHeight: shape.radius, transform: nil) } ?? CGPath(rect: plate.bounds, transform: nil)
        if animated, let old = lift.shape.presentation()?.path ?? lift.shape.path, old != path {
            let a = CABasicAnimation(keyPath: "path")
            a.fromValue = old
            a.toValue = path
            a.duration = LoomView.reorderCorners
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            lift.shape.add(a, forKey: "loom.reorder.corners")
        }
        lift.shape.path = path
    }

    private func placeGap(_ r: LoomReorder, slot: CGRect, animated: Bool) {
        guard let host = r.cardHost, let color = r.gapColor else {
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
            renderer.slideAdditively(gap, from: old.origin, to: frame.origin, curve: LoomView.reorderSlide)
        }
    }

    func reorderActions(for e: Element) -> (group: Element, actions: [ReorderMove.Action])? {
        guard reorder == nil, let (fe, group) = reorderItem(containing: e), let index = reorderIndex(fe, group), let range = moveRange(fe, around: index) else { return nil }
        let horizontal = group.layoutChildren.first?.layoutParent.map(LoomView.lineIsHorizontal) ?? false
        let actions = ReorderMove.actions(from: index, in: range, horizontal: horizontal) { runtime.environment?.localized($0) }
        return (group, actions)
    }

    func accessibilityMove(_ group: Element, by offset: Int) -> Bool {
        guard reorder == nil, let fe = group.parent, fe.kind == .forEach, fe.style.onMove != nil, let from = reorderIndex(fe, group) else { return false }
        guard let range = moveRange(fe, around: from), let to = ReorderMove.destination(from: from, by: offset, in: range),
              runtime.moveRow(fe, from: from, to: to) else { return false }
        updateForReorder(animation: 0, curve: nil)
        runtime.performMove(fe, from: from, to: to)
        postLayoutChange()
        return true
    }
}
