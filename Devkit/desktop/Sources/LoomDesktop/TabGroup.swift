import CLoomHost
import Foundation
import LoomCore
#if os(Linux) || os(Windows)
import LoomUI

private extension Screen {
    var stillsTabs: Bool { hostingView == nil ? reducesMotion : LoomTabGroup.reduceMotion() }
    var tabTime: Double { hostingView == nil ? clock.now : LoomTabGroup.now() }
    var tabEventTime: Double { hostingView == nil ? clock.now : LoomTabGroup.eventTime() }
}
#else
private extension Screen {
    var stillsTabs: Bool { reducesMotion }
    var tabTime: Double { clock.now }
    var tabEventTime: Double { clock.now }
}
#endif

extension TabGroupPoses.Pose: Blended {
    func blended(_ to: TabGroupPoses.Pose, _ t: Double) -> TabGroupPoses.Pose {
        TabGroupPoses.Pose(offset: CGFloat(Double(offset).blended(Double(to.offset), t)), scale: CGFloat(Double(scale).blended(Double(to.scale), t)))
    }

    func affine(_ e: Element, _ frame: CGRect) -> Affine {
        let anchor = e.style.transformAnchor, x = Double(frame.minX + frame.width * anchor.x), y = Double(frame.minY + frame.height * anchor.y)
        return Affine.translation(-x, -y).then(.scale(Double(scale), Double(scale))).then(.translation(x + Double(offset), y))
    }
}

extension CGRect: Blended {
    func blended(_ to: CGRect, _ t: Double) -> CGRect { CGRect(origin: origin.blended(to.origin, t), size: size.blended(to.size, t)) }
}

private extension LoomSegmentsTransition {
    var curve: LoomCurve? {
        switch self {
        case .immediate: return nil
        case let .spring(duration): return LoomSlideMotion.curve(over: duration)
        case let .easeOut(duration): return LoomCurve(kind: .timing("easeOut"), duration: duration, delay: 0)
        }
    }
}

final class TabGroup {
    static var holdHand: (Bool) -> Void = { $0 ? loom_cursor_hold(UInt32(LOOM_CURSOR_CLOSED_HAND)) : loom_cursor_release() }

    #if os(Linux) || os(Windows)
    static var lensEnabled: () -> Bool = { LoomTabGroup.lensEnabled() }
    #else
    static var lensEnabled: () -> Bool = { true }
    #endif

    private let id: String
    private let stateName: String
    private let overlap: CGFloat
    let inks: (neutral: String, selected: String)?
    private(set) weak var group: Element?
    private(set) weak var container: Element?
    private var items: [Element] = []
    private(set) var icons: [Element] = []
    private var state: LoomTabGroupState
    private var poses = TabGroupPoses()
    private var moves: [ObjectIdentifier: Track<TabGroupPoses.Pose>] = [:]
    private var place = Track(CGRect.zero)
    private var pill = Track(1.0)
    private var plate = Track(0.0)
    private(set) weak var pickup: Element?
    private var pickupFrame = CGRect.zero
    private var pickupPlate = Track(0.0)
    private var lens: TabLens?
    private var pickupLens: TabLens?
    private var stretched: (bar: Element, by: LoomGlassStretch)?
    private var isStill = false
    var magnification: CGFloat = 1
    var keepsIcons = false

    init?(_ document: Document) {
        guard let id = document.meta["tabGroup"]?.asString, !id.isEmpty else { return nil }
        self.id = id
        stateName = document.meta["tabGroupState"]?.asString ?? "tabGroup"
        state = LoomTabGroupState(elastic: document.meta["tabGroupElasticSelection"] == .bool(true))
        overlap = CGFloat(document.meta["tabGroupOverlap"]?.asDouble ?? 0)
        inks = document.meta["tabGroupInk"]?.asString.flatMap { neutral in document.meta["tabGroupSelectedInk"]?.asString.map { (neutral, $0) } }
    }

    deinit {
        if isReordering { Self.holdHand(false) }
    }

    var isEmpty: Bool { items.isEmpty }
    var hasLens: Bool { state.hasGlassLens }
    var showsLens: Bool { pill.target > 0 }
    var bar: CGRect { CGRect(origin: CGPoint(x: -origin.x, y: -origin.y), size: state.contents.size) }
    var isHeld: Bool { state.gesture != nil }
    var isReordering: Bool { state.reorderGesture != nil }

    func sync(_ screen: Screen) {
        guard let found = LoomTabGroupElements(id, in: screen.runtime.root) else {
            cancel(screen, animated: false)
            (items, icons) = ([], [])
            state.removeItems()
            (group, container) = (nil, nil)
            return
        }
        if found.group.style.disabled || screen.isBusy(found.group) { cancel(screen, animated: false) }
        let settings = settings(screen)
        let contents = LoomTabGroupState.Contents(size: LoomFocusTraversal.absoluteFrame(found.group).size, keys: found.items.map(ObjectIdentifier.init), ids: found.items.map(\.style.id))
        let change = state.change(to: settings, contents, groupChanged: group !== found.group)
        if change.cancels { cancel(screen, animated: false) }
        (group, container, items, icons) = (found.group, found.container, found.items, [])
        state.apply(settings, contents)
        if change.rebuilds {
            poses.keep(contents.keys)
            moves = moves.filter { contents.keys.contains($0.key) }
        }
        if settings.hidden { return }
        let lensChanged = followLensMode(screen)
        if isStill != screen.stillsTabs {
            isStill.toggle()
            cancel(screen, animated: false)
            select(screen, animated: false)
        }
        if pickup != nil, !isReordering, pickupPlate.value(at: screen.clock.now) == 0 { dropPickup() }
        icons = lens == nil || inks == nil ? [] : LoomTabGroupElements.icons(id, in: items)
        let refresh = state.refresh(after: change, lensChanged: lensChanged, pickedUp: pickup != nil) { !poses.isPlaced(centers, pixelScale: screen.painter.scale) }
        if refresh.placesItems { placeItems(screen, .immediate) }
        switch refresh.selection {
        case .jumps: select(screen, animated: false)
        case let .follows(reordering): moveMarker(screen, reordering ? settling(screen) : .immediate)
        case .slides: select(screen, animated: true)
        }
    }

    private func followLensMode(_ screen: Screen) -> Bool {
        let shows = screen.painter.glass.enabled && Self.lensEnabled()
        guard shows != (lens != nil) else { return false }
        finish(screen, .immediate)
        dropPickup()
        lens = shows ? freshLens : nil
        state.hasGlassLens = shows
        for e in items { pose(e, scale: 1, .immediate, at: screen.clock.now) }
        return true
    }

    private var freshLens: TabLens { TabLens(followsTabs: container !== group) }

    private func dropPickup() { (pickup, pickupLens) = (nil, nil) }

    private func settings(_ screen: Screen) -> LoomTabGroupState.Settings { LoomTabGroupState.Settings(screen.runtime.value(of: stateName) ?? .null) }

    private func local(_ p: CGPoint) -> CGPoint {
        let frame = group.map(LoomFocusTraversal.absoluteFrame) ?? .zero
        return CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)
    }

    private func hits(_ p: CGPoint) -> Bool {
        let size = state.contents.size, radius = min(size.width, size.height) / 2
        let x = min(max(p.x, radius), size.width - radius), y = min(max(p.y, radius), size.height - radius)
        return hypot(p.x - x, p.y - y) <= radius
    }

    func press(_ screen: Screen, at p: CGPoint) -> Bool {
        _ = followLensMode(screen)
        let p = local(p), layout = layout(screen), now = screen.clock.now, pressedAt = screen.tabEventTime
        guard let group, !group.style.disabled, !screen.isBusy(group), hits(p), !settings(screen).hidden,
              let index = state.item(at: p, in: layout, shownCenter: { shownCenter($0, at: now) }) else { return false }
        finish(screen, .immediate)
        dropPickup()
        let rest = rest(items[index]).midX + origin.x, center = state.allowsReordering ? shownCenter(index, at: now) : layout.itemFrames[index].midX
        state.press(index, at: p, center: center, resting: rest + poses[ObjectIdentifier(items[index])].offset, timestamp: pressedAt, in: layout)
        if state.gesture?.heldPosition != nil { pose(items[index], offset: center - rest, .immediate, at: now) }
        select(screen, animated: true)
        stretch(screen, to: p, state.barLift)
        return true
    }

    func drag(_ screen: Screen, to p: CGPoint) -> Bool { drag(screen, to: p, at: screen.tabEventTime) }

    private func drag(_ screen: Screen, to p: CGPoint, at timestamp: Double) -> Bool {
        guard isHeld else { return false }
        let p = state.followed(local(p))
        stretch(screen, to: p, state.barPull, follows: state.barFollows(at: timestamp))
        switch state.drag(to: p, timestamp: timestamp, in: layout(screen)) {
        case .none, .still, .selects(moved: false): if state.stretches { moveMarker(screen, .immediate) }
        case .selects(moved: true): select(screen, animated: false)
        case let .reorders(started):
            guard let source = state.gesture?.sourceIndex else { break }
            if started {
                Self.holdHand(true)
                relax(screen, animated: !screen.stillsTabs)
                select(screen, animated: false)
                if !screen.stillsTabs { (pickup, pickupPlate, pickupLens) = (items[source], Track(1), lens.map { _ in freshLens }) }
            }
            placeItems(screen, settling(screen))
            moveMarker(screen, source == state.selectedIndex ? .immediate : settling(screen))
        }
        return true
    }

    func release(_ screen: Screen, at p: CGPoint) -> Bool {
        guard let pressed = state.gesture else { return false }
        if pressed.reordersTabs { return drop(screen, at: p) }
        if pressed.isDragging { _ = drag(screen, to: p, at: screen.tabTime) }
        let released = state.gesture ?? pressed
        finish(screen, settling(screen))
        let choice = state.choose(released)
        select(screen, animated: true, previews: false)
        switch choice {
        case let .repeated(index): _ = screen.runtime.handle("tabRepeat", [.int(index)])
        case let .selected(index): _ = screen.runtime.handle("tabSelect", [.int(index), .bool(pressed.isDragging)])
        }
        preview(screen, animated: true)
        return true
    }

    private func drop(_ screen: Screen, at p: CGPoint) -> Bool {
        guard layout(screen).keepsReorder(at: local(p)) else { return cancel(screen) }
        let shown = Dictionary(items.indices.map { (items[$0].style.id, shownCenter($0, at: screen.clock.now)) }, uniquingKeysWith: { first, _ in first })
        _ = state.drag(to: local(p), timestamp: screen.tabTime, in: layout(screen))
        guard let drag = state.reorderGesture else { return true }
        let id = items[drag.sourceIndex].style.id
        state.reorder(drag)
        finish(screen, settling(screen), placesItems: false)
        if drag.sourceIndex != drag.destination {
            _ = screen.runtime.handle("tabReorder", [.int(drag.sourceIndex), .int(drag.destination)])
            screen.layOut()
            sync(screen)
            if pickup != nil { pickup = items.first { $0.style.id == id } }
        }
        placeItems(screen, settling(screen), from: shown)
        moveMarker(screen, settling(screen))
        return true
    }

    @discardableResult
    func cancel(_ screen: Screen, animated: Bool = true) -> Bool {
        let transition = animated ? settling(screen) : .immediate
        guard let gesture = state.gesture else {
            if !animated { relax(screen, animated: false) }
            if !animated, pickup != nil {
                dropPickup()
                moveMarker(screen, .immediate)
            }
            return false
        }
        finish(screen, transition)
        if gesture.reordersTabs { moveMarker(screen, transition) } else { select(screen, animated: animated) }
        return true
    }

    private func settling(_ screen: Screen) -> LoomSegmentsTransition { .settlingTabs(reduceMotion: screen.stillsTabs) }

    private func finish(_ screen: Screen, _ transition: LoomSegmentsTransition, placesItems: Bool = true) {
        guard let ended = state.endGesture() else { return }
        relax(screen, animated: transition.duration > 0)
        if placesItems, ended.reordersTabs || ended.heldPosition != nil { placeItems(screen, transition) }
        guard ended.reordersTabs else { return }
        Self.holdHand(false)
        _ = pickupPlate.aim(0, transition.curve, at: screen.clock.now)
        pickupLens?.aim(TabGroupPill.dropped(pickupFrame), progress: 0, animated: true, at: screen.clock.now)
        if transition.duration == 0 { dropPickup() }
    }

    private func stretch(_ screen: Screen, to point: CGPoint, _ spring: LoomGlassPressSpringParameters?, follows: Bool = true) {
        guard !screen.stillsTabs, let group, let stretch = state.barStretch(to: point) else { return }
        if follows {
            stretched = (group, stretch)
            screen.painter.stretch(group, stretch, spring)
        }
        if lens != nil { screen.painter.glow(group, at: point) }
    }

    private func relax(_ screen: Screen, animated: Bool) {
        guard let bar = stretched?.bar else { return }
        screen.painter.stretch(bar, .identity, animated ? state.barDrop : nil)
        screen.painter.glow(bar, at: nil)
        stretched = animated ? (bar, .identity) : nil
    }

    private func preview(_ screen: Screen, animated: Bool) {
        if let index = state.updatePreview() { _ = screen.runtime.handle("tabPreview", [.int(index), .bool(animated)]) }
    }

    private func select(_ screen: Screen, animated: Bool, previews: Bool = true) {
        let still = screen.stillsTabs, animated = animated && !still, transition = LoomSegmentsTransition.selectingTab(animated: animated)
        for (index, e) in items.enumerated() { pose(e, scale: state.itemScale(index, nativeLens: lens != nil, reduceMotion: still), transition, at: screen.clock.now) }
        moveMarker(screen, transition)
        if previews { preview(screen, animated: animated) }
    }

    private func shownCenter(_ index: Int, at time: Double) -> CGFloat {
        let e = items[index]
        return rest(e).midX + origin.x + (moves[ObjectIdentifier(e)]?.value(at: time).offset ?? 0)
    }

    private func layout(_ screen: Screen) -> LoomTabGroupLayout {
        LoomTabGroupLayout(size: state.contents.size, count: items.count, scale: screen.painter.scale, rightToLeft: screen.rightToLeft, overlap: overlap)
    }

    private var origin: CGPoint {
        guard let group, let container, container !== group else { return .zero }
        let outer = LoomFocusTraversal.absoluteFrame(group), inner = LoomFocusTraversal.absoluteFrame(container)
        return CGPoint(x: inner.minX - outer.minX, y: inner.minY - outer.minY)
    }

    private func rest(_ e: Element) -> CGRect {
        guard let container else { return e.frame }
        let outer = LoomFocusTraversal.absoluteFrame(container)
        return LoomFocusTraversal.absoluteFrame(e).offsetBy(dx: -outer.minX, dy: -outer.minY)
    }

    private var centers: [(item: ObjectIdentifier, center: CGFloat)] { items.map { (ObjectIdentifier($0), rest($0).midX) } }

    private func placeItems(_ screen: Screen, _ transition: LoomSegmentsTransition, from shown: [String: CGFloat] = [:]) {
        let layout = layout(screen), origin = origin.x, dragged = state.reorderGesture?.sourceIndex
        for (index, e) in items.enumerated() {
            let rest = rest(e), center = rest.midX + origin, offset = state.itemCenter(index, width: rest.width, in: layout) - center
            pose(e, offset: offset, index == dragged ? .immediate : transition, at: screen.clock.now, from: shown[e.style.id].map { $0 - center })
            if index == dragged {
                pickupFrame = LoomTabGroupLayout.lifted(rest.offsetBy(dx: offset, dy: 0), nativeLens: false)
                pickupLens?.aim(pickupFrame, progress: 1, animated: false, at: screen.clock.now)
            }
        }
        poses.place(centers, pixelScale: screen.painter.scale)
    }

    private func pose(_ e: Element, offset: CGFloat? = nil, scale: CGFloat? = nil, _ transition: LoomSegmentsTransition, at time: Double, from shown: CGFloat? = nil) {
        let id = ObjectIdentifier(e)
        guard poses.set(id, offset: offset, scale: scale) || shown != nil else { return }
        if let shown { moves[id] = Track(TabGroupPoses.Pose(offset: shown, scale: poses[id].scale)) }
        _ = moves[id, default: Track(TabGroupPoses.Pose())].aim(poses[id], transition.curve, at: time)
    }

    private func moveMarker(_ screen: Screen, _ transition: LoomSegmentsTransition) {
        let look = state.pill(in: layout(screen), nativeLens: lens != nil, reduceMotion: screen.stillsTabs, origin: origin, press: stretched?.by) { (rest(items[$0]), poses[ObjectIdentifier(items[$0])].offset) }
        let fade = transition.duration > 0 ? LoomSegmentsTransition.easeOut(transition.duration).curve : nil
        _ = place.aim(look.frame, transition.curve, at: screen.clock.now)
        lens?.aim(look.frame, progress: look.isLifted ? 1 : 0, animated: transition.duration > 0, at: screen.clock.now)
        _ = pill.aim(Double(lens == nil ? look.pill : look.lens), fade, at: screen.clock.now)
        _ = plate.aim(Double(look.plate), fade, at: screen.clock.now)
    }

    func pose(of e: Element, at time: Double) -> (pose: TabGroupPoses.Pose, moves: Bool)? {
        let grown = magnification != 1 && state.contents.keys.contains(ObjectIdentifier(e)) ? magnification : 1
        guard let move = moves[ObjectIdentifier(e)] else { return grown == 1 ? nil : (TabGroupPoses.Pose(scale: grown), false) }
        let pose = move.value(at: time), runs = move.moves(at: time)
        if !runs, pose == TabGroupPoses.Pose() { moves[ObjectIdentifier(e)] = nil }
        return (TabGroupPoses.Pose(offset: pose.offset, scale: pose.scale * grown), runs)
    }

    func look(at time: Double) -> TabLens.Look? { lens?.look(at: time) }
    func pickedLook(at time: Double) -> TabLens.Look? { pickup == nil ? nil : pickupLens?.look(at: time) }
    func holdsBack(_ e: Element) -> Bool { keepsIcons && icons.contains { $0 === e } }

    func marker(at time: Double) -> Marker {
        let plates = [(place.value(at: time), place.target.height / 2, plate.value(at: time)), (pickupFrame, 28, pickup == nil ? 0 : pickupPlate.value(at: time))]
        let moves = [place.moves(at: time), pill.moves(at: time), plate.moves(at: time), pickup != nil && pickupPlate.moves(at: time)].contains(true)
        return Marker(frame: place.value(at: time), pill: pill.value(at: time), plates: plates, moves: moves)
    }

    struct Marker {
        let frame: CGRect
        let pill: Double
        let plates: [(frame: CGRect, radius: CGFloat, opacity: Double)]
        let moves: Bool
    }
}

extension Painter {
    func drawMarker(_ tabs: TabGroup, _ c: Canvas) {
        guard !tabs.isEmpty else { return }
        let marker = tabs.marker(at: time), text = palette.ink(.token("text"), "text"), card = palette.ink(.token("card"), "card")
        if marker.moves { again(1.0 / 60) }
        drawPill(marker.frame, .smooth(marker.plates[0].radius, marker.frame.size), opacity: marker.pill, c)
        for plate in marker.plates where plate.opacity > 0 {
            let radii = Radii.smooth(plate.radius, plate.frame.size)
            let draw = { (c: Canvas) in
                c.shaded(dx: 0, dy: 2, radius: 10, Ink(0, 0, 0, 0.2)) {
                    c.fill(plate.frame, radii, card.opaque(0.85))
                    c.fill(plate.frame, radii, nil, border: 0.5, borderInk: text.opaque(0.1))
                }
                return true
            }
            let faded = c.moved(0, 0, opacity: plate.opacity)
            if plate.opacity == 1 || !faded.faded(draw) { _ = draw(faded) }
        }
    }
}
