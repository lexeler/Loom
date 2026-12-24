import CLoomHost
import Foundation
import LoomCore

typealias SwipeOption = LoomSwipeOptionFields

extension LoomSwipeOptionFields {
    static func fields(_ e: Element) -> LoomRecord? {
        guard !e.style.disabled, e.style.onReveal != nil, case let .record(fields) = e.style.reveal else { return nil }
        return fields
    }

    static func drags(_ fields: LoomRecord) -> Bool { LoomSwipeOptionLists.drags(fields) }

    static func all(_ e: Element) -> [SwipeOption] {
        guard let fields = fields(e), !drags(fields) else { return [] }
        return list(fields["leading"]) + list(fields["trailing"])
    }
}

final class RowSwipe {
    private(set) weak var element: Element?
    let id: String
    let rowSize: CGSize
    var lists: LoomSwipeOptionLists
    var options: [SwipeOption]
    var layout: LoomSwipeLayout
    var run: LoomSwipeRun
    var pressed: Int?
    var aimed = false
    var delivered = false
    var refills = false

    init(_ e: Element, direction: CGFloat, lists: LoomSwipeOptionLists, options: [SwipeOption], layout: LoomSwipeLayout, time: Double) {
        element = e
        id = e.style.id
        rowSize = e.frame.size
        (self.lists, self.options, self.layout) = (lists, options, layout)
        run = LoomSwipeRun(direction: direction, time: time)
        configure(animated: false)
    }

    var direction: CGFloat { run.direction }
    var motion: LoomSwipeMotion { run.motion }

    var primary: SwipeOption? { direction > 0 ? options.first : options.last }
    var filling: Bool { run.isFilling }

    func configure(animated: Bool) {
        run.configure(layout.parameters(isDestructive: primary?.destructive ?? false), animated: animated)
    }

    func button(at p: CGPoint) -> Int? { layout.button(at: p, in: motion) }
}

final class RowSwipes {
    private enum Gesture {
        case row
        case drag(Element, LoomSwipeSamples)
        case view(Element, CGFloat)
    }

    private let type: Typesetter
    private let images: Images
    private let clock: Clock
    var perform: (Int32, Element, [Value]) -> Void = { _, _, _ in }
    var reducesMotion: () -> Bool = { false }
    var allows: ((CGFloat) -> Bool)?
    private(set) var open: RowSwipe?
    private var closing: [RowSwipe] = []
    private var gesture: Gesture?

    init(type: Typesetter, images: Images, clock: Clock) {
        (self.type, self.images, self.clock) = (type, images, clock)
    }

    var tracks: Bool { gesture != nil }
    var elements: [Element] { ([open] + closing).compactMap { $0?.element } }

    var isEmpty: Bool { open == nil && closing.isEmpty }

    func swipe(_ e: Element) -> RowSwipe? {
        guard open != nil || !closing.isEmpty else { return nil }
        return open?.element === e ? open : closing.first { $0.element === e }
    }

    func offset(_ e: Element) -> CGFloat {
        swipe(e).map { $0.layout.header($0.motion).offset } ?? 0
    }

    static func claims(_ e: Element, at x: CGFloat) -> Bool {
        guard let fields = SwipeOption.fields(e), LoomSwipeOptionLists.isOffered(fields) else { return false }
        return LoomSwipeOptionLists.edgeClaims(fields) { (x, e.frame.width) }
    }

    func begin(_ e: Element, by dx: CGFloat) -> Bool {
        guard let fields = SwipeOption.fields(e) else { return false }
        let now = clock.now
        if open?.element !== e, allows?((dx > 0) != e.rightToLeft ? 1 : -1) == false { return false }
        guard SwipeOption.drags(fields) else {
            guard let swipe = take(e, fields, direction: dx > 0 ? 1 : -1, now) else { return false }
            swipe.run.begin()
            swipe.run.samples.add(0, at: now)
            swipe.pressed = nil
            swipe.delivered = false
            gesture = .row
            move(by: dx)
            return true
        }
        guard LoomSwipeOptionLists.allowsDrag(fields, direction: dx, rightToLeft: e.rightToLeft) else { return false }
        shut()
        var samples = LoomSwipeSamples()
        samples.add(0, at: now)
        gesture = .drag(e, samples)
        report(e, samples, "began", now)
        move(by: dx)
        return true
    }

    func beginView(_ e: Element, by dx: CGFloat) {
        gesture = .view(e, dx)
    }

    func move(by dx: CGFloat) {
        let now = clock.now
        loom_host_redraw()
        switch gesture {
        case .row:
            guard let swipe = open else { return gesture = nil }
            _ = swipe.run.drag(to: swipe.run.samples.translation + dx, sampledAt: now, now: now, reduceMotion: reducesMotion())
        case .drag(let e, var samples):
            samples.add(samples.translation + dx, at: now)
            gesture = .drag(e, samples)
            report(e, samples, "changed", now)
        case let .view(e, moved): gesture = .view(e, moved + dx)
        case nil: break
        }
    }

    func lift(cancelled: Bool = false) {
        guard let ended = gesture else { return }
        let now = clock.now
        gesture = nil
        loom_host_redraw()
        switch ended {
        case .row:
            guard let swipe = open else { return }
            if swipe.run.lift(at: swipe.run.samples.translation, sampledAt: now, now: now, cancelled: cancelled, animated: !reducesMotion()), let option = swipe.primary { deliver(swipe, option) }
        case let .drag(e, samples): report(e, samples, cancelled ? "cancelled" : "ended", now)
        case let .view(e, moved):
            guard !cancelled, abs(moved) > 50, !e.style.disabled, let action = e.style.onSwipe else { return }
            perform(action, e, [.int((moved > 0) != e.rightToLeft ? -1 : 1)])
        }
    }

    @discardableResult
    func close() -> Bool {
        lift(cancelled: true)
        guard let swipe = open, !swipe.filling, swipe.motion.wantsOpen else { return false }
        settle(swipe)
        return true
    }

    func press(_ p: CGPoint, inside: Bool) -> Bool {
        lift(cancelled: true)
        guard let swipe = open else { return false }
        swipe.run.catchUp(to: clock.now)
        if let index = swipe.button(at: p) {
            swipe.pressed = index
            swipe.aimed = true
            loom_host_redraw()
            return true
        }
        close()
        return inside
    }

    func aim(_ p: CGPoint) {
        guard let swipe = open, let pressed = swipe.pressed else { return }
        swipe.aimed = swipe.button(at: p) == pressed
        loom_host_redraw()
    }

    func release(_ p: CGPoint) {
        guard let swipe = open, let pressed = swipe.pressed else { return }
        swipe.pressed = nil
        loom_host_redraw()
        if swipe.button(at: p) == pressed, swipe.options.indices.contains(pressed) { deliver(swipe, swipe.options[pressed]) }
    }

    func update(root: Element) -> Bool {
        let now = clock.now
        for swipe in ([open] + closing).compactMap({ $0 }) where !sync(swipe, root, now) { drop(swipe) }
        return ([open] + closing).contains { $0?.motion.isAtRest == false }
    }

    private func sync(_ swipe: RowSwipe, _ root: Element, _ now: Double) -> Bool {
        guard let e = swipe.element, e.parent != nil || e === root, sequence(first: e, next: \.parent).allSatisfy({ !$0.style.hidden }), e.style.id == swipe.id, e.frame.size == swipe.rowSize, let fields = SwipeOption.fields(e), !SwipeOption.drags(fields) else { return false }
        let lists = LoomSwipeOptionLists(fields)
        if lists != swipe.lists {
            let options = lists.options(direction: swipe.direction, rightToLeft: e.rightToLeft)
            guard options.map(\.group) == swipe.options.map(\.group), options.map(\.destructive) == swipe.options.map(\.destructive) else { return false }
            swipe.lists = lists
            if options != swipe.options {
                swipe.run.catchUp(to: now)
                (swipe.options, swipe.pressed) = (options, nil)
                swipe.layout = layout(options, swipe.direction, size: swipe.layout.size, pills: fields["style"]?.asString == "pills")
                swipe.configure(animated: !reducesMotion())
            }
            if swipe.run.awaitsUpdate { settle(swipe) }
        }
        swipe.run.catchUp(to: now)
        guard swipe.motion.isAtRest else { return true }
        if swipe.filling, !swipe.refills {
            swipe.refills = true
            clock.schedule(LoomSwipeRun.fillHold) { [weak self, weak swipe] in
                if let swipe, swipe.filling { self?.settle(swipe) }
            }
        }
        return swipe.filling || swipe.motion.wantsOpen
    }

    private func take(_ e: Element, _ fields: LoomRecord, direction: CGFloat, _ now: Double) -> RowSwipe? {
        if open?.element !== e { shut() }
        if open == nil, let index = closing.firstIndex(where: { $0.element === e }) { open = closing.remove(at: index) }
        if let swipe = open {
            switch swipe.run.resume(toward: direction, at: now) {
            case .refused: return nil
            case .ended: open = nil
            case .continues: break
            }
        }
        if open == nil {
            let lists = LoomSwipeOptionLists(fields), options = lists.options(direction: direction, rightToLeft: e.rightToLeft)
            guard !options.isEmpty else { return nil }
            let size = CGSize(width: max(0, e.frame.width - CGFloat(max(0, fields["trailingInset"]?.asDouble ?? 0))), height: e.frame.height)
            open = RowSwipe(e, direction: direction, lists: lists, options: options,
                            layout: layout(options, direction, size: size, pills: fields["style"]?.asString == "pills"), time: now)
        }
        return open
    }

    private func shut() {
        guard let swipe = open else { return }
        open = nil
        closing.append(swipe)
        if !swipe.filling { settle(swipe) }
    }

    private func drop(_ swipe: RowSwipe) {
        if open === swipe {
            open = nil
            if case .row = gesture { gesture = nil }
        }
        closing.removeAll { $0 === swipe }
    }

    private func settle(_ swipe: RowSwipe) {
        swipe.pressed = nil
        swipe.run.close(at: clock.now, animated: !reducesMotion())
        loom_host_redraw()
    }

    private func deliver(_ swipe: RowSwipe, _ option: SwipeOption) {
        guard !swipe.delivered, !swipe.run.awaitsUpdate, !swipe.filling, let e = swipe.element, let action = e.style.onReveal else { return }
        swipe.delivered = true
        if option.fill {
            swipe.refills = false
            swipe.run.fill(swipe.layout.size.width, at: clock.now, animated: !reducesMotion())
        } else if option.closeOnUpdate {
            swipe.run.awaitUpdate()
            clock.schedule(LoomSwipeRun.updateTimeout) { [weak self, weak swipe] in
                if let swipe, swipe.run.awaitsUpdate { self?.settle(swipe) }
            }
        } else {
            settle(swipe)
        }
        perform(action, e, [.string(option.id)])
    }

    private func report(_ e: Element, _ samples: LoomSwipeSamples, _ phase: String, _ now: Double) {
        guard let action = e.style.onReveal else { return }
        perform(action, e, [LoomSwipeSamples.report(phase: phase, translation: samples.translation, velocity: samples.velocity(at: now), width: e.frame.width, rightToLeft: e.rightToLeft)])
    }

    func title(_ option: SwipeOption, inside: Bool) -> TextBlock {
        let face = type.palette.face(FontSpec(size: inside ? 13 : 11, weight: "medium"))
        return type.line(option.title, face, inside ? type.palette.ink(option.iconColor, "white") : type.palette.ink(option.textColor, "secondary"))
    }

    private func layout(_ options: [SwipeOption], _ direction: CGFloat, size: CGSize, pills: Bool) -> LoomSwipeLayout {
        let buttons = options.map { option -> LoomSwipeLayout.Button in
            let icon = option.icon.isEmpty ? nil : images.size(option.icon).map { LoomSwipeLayout.Icon(size: $0) }
            let title = title(option, inside: icon == nil)
            return LoomSwipeLayout.Button(titleSize: CGSize(width: (title.widths.first ?? 0).rounded(.up), height: (title.ascent + title.descent).rounded(.up)), icon: icon)
        }
        let sample = type.line("", type.palette.face(FontSpec(size: 11, weight: "medium")), .clear)
        let metrics = LoomSwipeMetrics.fitting(height: size.height, buttons: buttons, pills: pills, titleLineHeight: CGFloat((sample.ascent + sample.descent).rounded(.up)))
        return LoomSwipeLayout(metrics: metrics, buttons: buttons, direction: direction, size: size, scale: 2)
    }
}

extension Painter {
    func paint(_ swipe: RowSwipe, under e: Element, on canvas: Canvas, at row: Affine) {
        let header = swipe.layout.header(swipe.motion)
        guard header.surfaceOpacity > 0, let fields = SwipeOption.fields(e), let ink = palette.ink(fields["surface"].flatMap { ColorRef($0) }) else { return }
        let inset = CGFloat(fields["surfaceInset"]?.asDouble ?? 3), bounds = CGRect(origin: .zero, size: swipe.layout.size)
        guard bounds.width > 2 * inset, bounds.height > 2 * inset else { return }
        var c = canvas
        c.t = row
        c.alpha *= Double(header.surfaceOpacity)
        c.fill(bounds.insetBy(dx: inset, dy: inset), Radii(fields["surfaceRadius"]?.asDouble ?? 14).clamped(bounds.size), ink)
    }

    func paint(_ swipe: RowSwipe, _ canvas: Canvas) {
        let layout = swipe.layout, header = layout.header(swipe.motion)
        guard header.distance > 0 else { return }
        canvas.clipping(header.strip, Radii()) { strip in
            for index in layout.drawingOrder {
                let frame = layout.buttonFrame(swipe.motion, index, distance: header.distance)
                guard frame.opacity > 0 else { continue }
                let option = swipe.options[index], inside = layout.buttons[index].icon == nil
                let middle = (x: Double(frame.slot.width / 2), y: Double(frame.slot.height / 2)), scale = Double(frame.scale)
                var c = strip
                c.alpha *= Double(frame.opacity)
                c.t = Affine.translation(-middle.x, -middle.y).then(.scale(scale, scale))
                    .then(.translation(middle.x + Double(header.strip.minX + frame.slot.minX), middle.y)).then(strip.t)
                let color = palette.ink(option.color, "accent")
                c.fill(frame.background, Radii(Double(frame.radius)).clamped(frame.background.size), swipe.pressed == index && swipe.aimed ? color.shaded(0.9) : color)
                if !inside {
                    draw(option.icon, c, frame.icon.offsetBy(dx: frame.background.minX, dy: frame.background.minY), Radii(), mode: "fit",
                         current: palette.ink(option.iconColor, "white"), tint: nil)
                }
                c.alpha *= Double(frame.titleOpacity)
                c.text(swipes.title(option, inside: inside), x: Double(frame.title.minX), y: Double(frame.title.minY), width: Double(frame.title.width), align: .center)
            }
        }
    }
}
