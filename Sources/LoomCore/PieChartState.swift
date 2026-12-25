import Foundation

public struct PieChartState<Color: Equatable, Badge: Equatable, Particle: Equatable> {
    public typealias Model = PieChartModel<Color, Badge, Particle>

    public struct Bubble {
        public let badge: Badge
        public let origin: CGPoint
        fileprivate let from: Double
        fileprivate let to: Double
        fileprivate let start: Double

        public func opacity(at time: Double) -> Double { from + (to - from) * PieChartBubble.fade.progress(at: time - start) }

        fileprivate func isFading(at time: Double) -> Bool { from != to && time < start + PieChartBubble.fade.duration }
    }

    public private(set) var model = Model()
    public private(set) var sectors: [PieChartSector] = []
    public private(set) var total: CGFloat = 0
    public private(set) var hovered: String?
    public private(set) var bubble: Bubble?
    public private(set) var leaving: Bubble?
    private var size = CGSize.zero
    private var countUp = PieChartCountUp()
    private var hover = PieChartHover()
    private var pointer: CGPoint?
    private var follows = true

    public init() {}

    public var layout: PieChartLayout { PieChartLayout(size: size, strokeWidth: model.strokeWidth) }

    public func isMoving(at time: Double) -> Bool { countUp.isRunning || hover.isRunning(at: time) }

    public func isFading(at time: Double) -> Bool { bubble?.isFading(at: time) == true || leaving?.isFading(at: time) == true }

    public mutating func update(model next: Model, size: CGSize, pointer: CGPoint?, still: Bool, at time: Double) {
        let isNew = next != model, moved = pointer != self.pointer, fades = moved || !isNew && size == self.size
        self.size = size
        if isNew {
            countUp.begin(next, from: model, at: time)
            model = next
            if !hover.ids.elementsEqual(model.items.lazy.map(\.id)) { aim(at: time) }
        }
        if still { countUp.cancel() } else { _ = countUp.advance(model, to: time) }
        lay(at: time)
        if moved { (self.pointer, follows) = (pointer, true) }
        let sector = follows ? pointer.flatMap { layout.sector(at: $0, in: sectors) } : nil, item = sector.map { model.items[$0.index] }
        if follows, item?.id != hovered {
            hovered = item?.id
            aim(at: time)
        }
        if leaving?.isFading(at: time) == false { leaving = nil }
        if let sector, let badge = item?.badge {
            bubble = Bubble(badge: badge, origin: layout.tooltipOrigin(sector), from: bubble?.from ?? (fades ? 0 : 1), to: 1, start: bubble?.start ?? time)
        } else if let bubble {
            leaving = Bubble(badge: bubble.badge, origin: bubble.origin, from: bubble.opacity(at: time), to: 0, start: time)
            self.bubble = nil
        }
    }

    public mutating func click(at point: CGPoint) -> String? {
        follows = false
        return layout.sector(at: point, in: sectors).map { model.items[$0.index].id }
    }

    public mutating func finishHover(at time: Double) {
        hover.finish(at: time)
        lay(at: time)
    }

    private mutating func aim(at time: Double) { hover.retarget(model.items.map(\.id), selected: hovered, at: time) }

    private mutating func lay(at time: Double) {
        let frame = hover.frame(at: time)
        (sectors, total) = layout.sectors(model, counting: countUp.counts) { hover.shrink($0, frame: frame) }
    }
}
