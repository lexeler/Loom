import Foundation
import LoomCore
import LoomLayoutPlans

private final class LoomSectionSlotSource {
    weak var sections: LoomSections?
}

public final class LoomSections {
    public static let settleDuration: TimeInterval = LoomPaging.settleDuration

    public let view: LoomView
    public var selectedIndex: Int { pages.selected }
    public var onSelect: ((Int) -> Void)?
    public var onPosition: ((CGFloat, Bool) -> Void)?
    public var canPage: ((CGPoint) -> Bool)?
    public var preparePage: ((Int) -> Void)?
    public var requestSelection: ((Int) -> Void)?
    public var routesWheelExternally = false
    public var onPageDetach: ((Int) -> Void)?

    let host: Host
    private(set) var pages: SectionPages
    let hostsContent: Bool
    private var renderedSlots: [String] = []
    private var paging = LoomPaging()
    private var monitor: LoomEventMonitor?
    private var laidOutRightToLeft = false

    init(frame: CGRect, host: Host, selected: Int, hostsContent: Bool) {
        self.host = host
        pages = SectionPages(count: host.contents.count, selected: selected)
        self.hostsContent = hostsContent
        let source = LoomSectionSlotSource()
        view = LoomView(document: LoomPlans.sections, frame: frame, media: { element, _ in source.sections.flatMap { $0.pages.index(ofSlot: element.style.image).flatMap($0.host.slot) } }, trust: .app)
        source.sections = self
        configureHost()
        view.onFrameSizeChange = { [weak self] _, _ in self?.layoutPages() }
        view.onHostLayout = { [weak self] in self?.followLayoutDirection() }
        view.onWindowWillChange = { [weak self] _ in self?.windowWillChange() }
        view.onWindowChange = { [weak self] change in
            guard case .attachment = change else { return }
            self?.windowDidChange()
        }
        laidOutRightToLeft = rightToLeft
        attach(selectedIndex)
        LoomView.liveSections.insert(self)
    }

    deinit {
        monitor?.cancel()
    }

    public var frame: CGRect { view.frame }
    public var bounds: CGRect { view.bounds }
    public var count: Int { host.contents.count }

    func followLayoutDirection() {
        guard laidOutRightToLeft != rightToLeft else { return }
        laidOutRightToLeft = rightToLeft
        paging.reset()
        for i in pages.order { host.stop(i) }
        settle(to: selectedIndex, animated: false)
    }

    func contentChanged(at index: Int, place: (SectionPages.Placement) -> Void) {
        pages.replaceContent(at: index)
        place(pages.placement(of: index))
        if pages.isAttached(index) { render() }
    }

    public func isAttached(_ index: Int) -> Bool { pages.isAttached(index) }

    private func render() {
        let slots = pages.order.compactMap { host.hasContent($0) ? pages.slot($0) : nil }
        guard slots != renderedSlots else { return }
        renderedSlots = slots
        host.mount(pages.order, in: view) {
            view.runtime.set("view", .record(["pages": .list(slots.map { .record(["slot": .string($0)]) })]))
            view.updateNow()
        }
    }

    private func windowWillChange() {
        monitor?.cancel()
        monitor = nil
        let interrupted = paging.isPaging
        paging.reset()
        if interrupted { settle(to: selectedIndex, animated: false) }
    }

    private func windowDidChange() {
        guard !routesWheelExternally, isInWindow, monitor == nil else { return }
        monitor = LoomView.input.monitor([.scroll]) { [weak self] event in
            guard let self, self.isOwnWindow(event.eventWindow) else { return false }
            return self.handleScrollEvent(event)
        }
    }

    func pageFrame(_ index: Int) -> CGRect {
        pages.frame(of: index, size: bounds.size, rightToLeft: rightToLeft)
    }

    private func layoutPages() {
        for index in pages.order where pages.placement(of: index) == .page {
            host.show(index, in: pageFrame(index))
        }
    }

    public func cancelPaging() {
        paging.reset()
        catchSettle()
        settle(to: selectedIndex, animated: false)
    }

    public func reset(count: Int, selected: Int) {
        pages.interrupt()
        paging.reset()
        pages.center()
        for i in pages.order { detach(i) }
        pages.restart(count: count, selected: selected)
        host.contents = Array(repeating: nil, count: pages.count)
        attach(selectedIndex)
    }

    private func attach(_ index: Int, parked: Bool = false) {
        guard !pages.isAttached(index) else { return }
        preparePage?(index)
        host.prepare(index, in: parked ? bounds : pageFrame(index), alpha: LoomSectionsPlan.contentAlpha(isParked: parked))
        pages.attach(index, parked: parked)
        render()
    }

    private func detach(_ index: Int) {
        guard pages.isAttached(index) else { return }
        pages.detach(index)
        host.stop(index)
        render()
        onPageDetach?(index)
    }

    public func select(_ index: Int, animated: Bool) {
        guard pages.contains(index), index != selectedIndex else { return }
        paging.reset()
        catchSettle()
        for i in pages.others where i != index { detach(i) }
        attach(index)
        settle(to: index, animated: animated)
    }

    private func catchSettle() {
        pages.catchSettle(at: host.settlingX(selectedIndex), rightToLeft: rightToLeft)
        for i in pages.order { host.stop(i) }
        for i in pages.distant { detach(i) }
        layoutPages()
    }

    private func settle(to target: Int, animated: Bool) {
        let current = pages.beginSettle()
        layoutPages()
        if pages.select(target) {
            attach(target)
            onSelect?(target)
        }
        pages.center()
        onPosition?(CGFloat(target), animated)
        guard animated else {
            layoutPages()
            finishSettle()
            return
        }
        let finish: (Bool) -> Void = { [weak self] _ in
            guard let self, self.pages.generation == current else { return }
            self.finishSettle()
        }
        LoomLayerTransaction.begin()
        if !host.hasContent(target) { LoomLayerTransaction.onCompletion { finish(true) } }
        for i in pages.order where i != target { host.move(i, to: pageFrame(i).origin) }
        host.move(target, to: pageFrame(target).origin, completion: finish)
        LoomLayerTransaction.commit()
    }

    private func finishSettle() {
        for i in pages.others { detach(i) }
    }

    private func canBeginPaging(towards delta: CGFloat, at point: CGPoint) -> Bool {
        guard pages.neighbor(towards: delta) != nil, let p = pointInView(routesWheelExternally ? point : nil), bounds.contains(p) else { return false }
        return canPage?(p) ?? true
    }

    @discardableResult
    public func handleScrollEvent(_ event: LoomInputEvent) -> Bool {
        let sign: CGFloat = rightToLeft ? -1 : 1
        let (consumed, step) = paging.handle(event, inverted: LoomView.isScrollInverted) { canBeginPaging(towards: $0 * sign, at: event.locationInWindow) }
        switch step {
        case .none: break
        case let .begin(delta):
            catchSettle()
            track(delta * sign)
        case let .track(delta): track(delta * sign)
        case .cancel: settle(to: selectedIndex, animated: true)
        case let .release(velocity):
            let target = pages.target(width: bounds.width, velocity: velocity * sign)
            if target != selectedIndex, let requestSelection {
                requestSelection(target)
            } else {
                settle(to: target, animated: true)
            }
        }
        return consumed
    }

    private func track(_ delta: CGFloat) {
        let width = bounds.width
        guard width > 0 else { return }
        if let neighbor = pages.track(delta, width: width) {
            attach(neighbor, parked: true)
            return
        }
        LoomLayerTransaction.still { layoutPages() }
        onPosition?(pages.position(width: width), false)
    }
}
