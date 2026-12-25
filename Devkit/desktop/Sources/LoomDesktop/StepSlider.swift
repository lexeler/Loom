import Foundation
import LoomCore

final class StepThumb {
    let element: Element
    var state = LoomStepSliderState()
    var waiting: (index: Int, cancel: () -> Void)?
    var sent: Int?

    init(_ element: Element) { self.element = element }

    func stopWaiting() {
        waiting?.cancel()
        waiting = nil
    }
}

extension Screen {
    private func stepThumb(_ e: Element) -> StepThumb {
        if let thumb = painter.stepThumbs[ObjectIdentifier(e)] { return thumb }
        let thumb = StepThumb(e)
        _ = thumb.state.show(currentValue(e.style), count: e.style.stepCount, changed: false, at: clock.now)
        painter.stepThumbs[ObjectIdentifier(e)] = thumb
        return thumb
    }

    func shownStep(_ e: Element) -> Int {
        let value = painter.stepThumbs[ObjectIdentifier(e)].map { Double($0.state.target) } ?? currentValue(e.style)
        return LoomStepSliderGeometry.index(of: value, count: e.style.stepCount)
    }

    func slideStep(_ e: Element, to local: CGPoint) {
        let thumb = stepThumb(e), track = painter.track(e)
        if !thumb.state.drag(toX: local.x, in: track),
           thumb.state.press(at: local, in: track, lifts: painter.glass.enabled, reduceMotion: reducesMotion, time: clock.now) != nil { thumb.stopWaiting() }
    }

    func releaseStep(_ e: Element) {
        guard !e.style.disabled, !isBusy(e) else { return painter.stepThumbs[ObjectIdentifier(e)] = nil }
        guard let thumb = painter.stepThumbs[ObjectIdentifier(e)], let release = thumb.state.release(reduceMotion: reducesMotion, time: clock.now),
              release.changes || (thumb.sent ?? release.index) != release.index else { return }
        thumb.waiting = (release.index, clock.schedule(LoomStepSliderMotion.applyDelay) { [weak self, weak thumb] in
            if let self, let thumb { self.report(thumb) }
        })
    }

    private func report(_ thumb: StepThumb) {
        guard let index = thumb.waiting?.index else { return }
        thumb.stopWaiting()
        guard !thumb.element.style.disabled, LoomLazyAnchor.isAttached(thumb.element, in: runtime) else { return }
        thumb.sent = index
        change(thumb.element, .int(index))
    }

    func reportSteps() {
        for thumb in painter.stepThumbs.values { report(thumb) }
        for child in nestedScreens { child.reportSteps() }
    }

    func chooseStep(_ step: Double, in e: Element) {
        let thumb = stepThumb(e)
        guard let index = thumb.state.step(LoomStepSliderGeometry.index(of: step, count: e.style.stepCount) - thumb.state.current) else { return }
        thumb.stopWaiting()
        change(e, .int(index))
    }

    func followSteps(dragged: Element?, at time: Double) {
        for (id, thumb) in painter.stepThumbs {
            let e = thumb.element
            _ = thumb.state.show(currentValue(e.style), count: e.style.stepCount, changed: false, at: time)
            let rests = e !== dragged && thumb.waiting == nil && thumb.state.heldUntil == nil && thumb.state.settle(at: time) == nil
            if rests || e.style.disabled || !LoomLazyAnchor.isAttached(e, in: runtime) { painter.stepThumbs[id] = nil }
        }
    }
}

extension Painter {
    private func markers(_ e: Element) -> [TextBlock] {
        LoomStepOption.markers(e.style.markers).map { type.line("A", palette.face(FontSpec(size: $0)), Ink(0, 0, 0)) }
    }

    private func track(_ e: Element, _ markers: [TextBlock]) -> LoomStepSliderGeometry {
        let s = e.style
        return LoomStepSliderGeometry(size: e.frame.size, count: s.stepCount, insets: s.logicalPadding, titled: s.stepsTitled, markerWidths: markers.map(\.size.width), scale: CGFloat(scale))
    }

    func track(_ e: Element) -> LoomStepSliderGeometry { track(e, markers(e)) }

    func steps(_ e: Element, _ canvas: Canvas) {
        let s = e.style, markers = markers(e), track = track(e, markers)
        guard track.count > 0 else { return }
        let width = e.frame.width, mirrored = s.flipsForRightToLeft
        var c = canvas
        if mirrored { c.t = Affine.scale(-1, 1).then(.translation(Double(width), 0)).then(canvas.t) }
        func place(_ r: CGRect) -> CGRect { mirrored ? CGRect(x: width - r.maxX, y: r.minY, width: r.width, height: r.height) : r }
        func write(_ block: TextBlock, _ frame: CGRect, _ ink: Ink, on c: Canvas) {
            let r = place(frame)
            c.text(block, x: Double(r.minX), y: Double(r.minY), width: Double(r.width), align: .start, tint: ink)
        }
        func upright(_ draw: (Canvas) -> Void) {
            let area = c.t.area(CGRect(origin: .zero, size: e.frame.size))
            guard c.t.isMirrored, c.turned(area, { canvas, _ in draw(canvas) }) else { return draw(c) }
        }
        let thumb = stepThumbs[ObjectIdentifier(e)]?.state
        if thumb?.settle(at: time) != nil { again(1.0 / 60) }
        if let end = thumb?.heldUntil { again(max(0, end - time)) }
        let position = thumb?.position(at: time) ?? CGFloat(LoomStepSliderGeometry.index(of: s.value, count: s.stepCount))
        let knob = track.thumbRect(at: position), line = track.lineRect, marks = track.marks
        let on = palette.ink(s.tint, "accent"), off = palette.ink(s.offTint, "secondary"), card = palette.ink(.token("card"), "card")
        c.fill(place(CGRect(x: line.minX, y: line.minY, width: knob.midX - line.minX, height: line.height)), on)
        c.fill(place(CGRect(x: knob.midX, y: line.minY, width: line.maxX - knob.midX, height: line.height)), off)
        for step in marks { c.fill(place(track.squareRect(step)), card) }
        for step in marks {
            c.fill(place(track.dotRect(step)), Radii(Double(LoomStepSliderGeometry.dot) / 2), LoomStepSliderGeometry.isPassed(step, at: position) ? on : off)
        }
        upright { c in
            let text = palette.ink(.token("text"), "text")
            for (index, block) in markers.enumerated() { write(block, track.markerRect(index, size: block.size), text, on: c) }
            guard s.stepsTitled, track.per > 0 else { return }
            let face = palette.face(FontSpec(size: 12)), secondary = palette.ink(.token("secondary"), "secondary")
            var next = 0
            for (step, option) in LoomStepOption.read(s.steps).enumerated() where !option.title.isEmpty || !option.image.isEmpty {
                guard step >= next || step == track.count - 1 else { continue }
                next = step + track.titleStride
                let block = type.line(option.title, face, Ink(0, 0, 0))
                guard track.count > 1 else {
                    write(block, track.captionRect(size: block.size), secondary, on: c)
                    continue
                }
                let picture: CGSize? = option.image.isEmpty ? nil : images.size(option.image) ?? .zero
                let frames = track.titleRects(step, title: block.size, image: picture)
                if let frame = frames.image, !frame.isEmpty { image(e, self.face(e, option.image), c, place(frame), Radii()) }
                write(block, frames.title, secondary, on: c)
            }
        }
        if drawGlassStep(e, c, place(knob)) { return }
        c.fill(place(knob), Radii(10), Ink(1, 1, 1), border: 0.5, borderInk: palette.ink(.token("separator"), "separator"))
    }
}
