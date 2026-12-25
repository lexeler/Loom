import Foundation

public struct PieChartCount: Equatable {
    public var value: Int
    public var time: CGFloat

    public init(value: Int, time: CGFloat) {
        self.value = value
        self.time = time
    }
}

public struct PieChartModel<Color: Equatable, Badge: Equatable, Particle: Equatable>: Equatable {
    public typealias Count = PieChartCount

    public struct Item: Equatable {
        public var id: String
        public var count: Int
        public var color: Color
        public var badge: Badge?
        public var particle: Particle?

        public init(id: String, count: Int, color: Color, badge: Badge? = nil, particle: Particle? = nil) {
            self.id = id
            self.count = count
            self.color = color
            self.badge = badge
            self.particle = particle
        }
    }

    public var items: [Item]
    public var text = ""
    public var stroke: Color?
    public var strokeWidth: CGFloat = 1
    public var textColor: Color?
    public var labelColor: Color?
    public var tooltipTint: Color?
    public var dark = false
    public var particleScale: CGFloat = 2

    public init(items: [Item] = []) { self.items = items }

    public static func items(_ value: Value, color: (ColorRef?) -> Color, badge: (Value) -> Badge?, particle: (String) -> Particle?) -> [Item] {
        (value.asList ?? []).enumerated().compactMap { index, entry in
            guard case let .record(fields) = entry else { return nil }
            let count = fields["count"]?.asDouble.map { $0.isFinite ? Int(max(0, min(9.2e18, $0))) : 0 } ?? 0
            return Item(id: fields["id"].map(\.text) ?? String(index), count: count, color: color(fields["color"].flatMap { ColorRef($0) }),
                        badge: fields["badge"].flatMap(badge), particle: fields["particle"]?.asString.flatMap { $0.isEmpty ? nil : particle($0) })
        }
    }

    public func shown(_ item: Item, counting: [String: Count]) -> Int {
        counting[item.id]?.value ?? item.count
    }

    public func counts(from previous: Self, counting: [String: Count]) -> [String: Count] {
        var updated = counting
        let old = Dictionary(previous.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for item in items {
            if let prev = old[item.id] {
                guard prev != item else { continue }
                updated[item.id] = Count(value: updated[item.id]?.value ?? prev.count, time: 0)
            } else {
                updated[item.id] = Count(value: 0, time: 0)
            }
        }
        if previous.items.isEmpty, !items.isEmpty {
            let average = items.reduce(0) { $0 + CGFloat($1.count) } / CGFloat(items.count)
            let mean = Int(min(9.2e18, average))
            for item in items { updated[item.id] = Count(value: mean, time: 0) }
        }
        let valid = Set(items.map { $0.id })
        return updated.filter { valid.contains($0.key) }
    }

    public func stepCount(_ counting: inout [String: Count]) {
        let targets = Dictionary(items.map { ($0.id, $0.count) }, uniquingKeysWith: { a, _ in a })
        for (key, value) in counting {
            guard let target = targets[key] else { continue }
            let d = CGFloat(target - value.value)
            let time = value.time + 0.016 / 3
            let result = d * CGFloat(LoomPieChartSimulation.easeInOut(Double(time)))
            let current = Int(result < 0 ? floor(result) : ceil(result))
            if current == 0 {
                counting[key] = nil
            } else {
                counting[key] = Count(value: value.value + current, time: time)
            }
        }
    }
}

public struct PieChartSector: Equatable {
    public let index: Int
    public let count: Int
    public let start: CGFloat
    public let end: CGFloat
    public let radius: CGFloat

    public init(index: Int, count: Int, start: CGFloat, end: CGFloat, radius: CGFloat) {
        self.index = index
        self.count = count
        self.start = start
        self.end = end
        self.radius = radius
    }

    public var middle: CGFloat { (start + end) / 2 }
}

public struct PieChartCountUp {
    public static let rate = 60.0

    public private(set) var counts: [String: PieChartCount] = [:]
    public private(set) var steps = 0
    private var start = 0.0

    public init() {}

    public var isRunning: Bool { !counts.isEmpty }

    public mutating func cancel() { counts = [:] }

    public mutating func begin<Color, Badge, Particle>(_ model: PieChartModel<Color, Badge, Particle>, from previous: PieChartModel<Color, Badge, Particle>, at time: Double) {
        counts = model.counts(from: previous, counting: counts)
        guard isRunning else { return }
        start = time
        steps = 1
        model.stepCount(&counts)
    }

    public mutating func advance<Color, Badge, Particle>(_ model: PieChartModel<Color, Badge, Particle>, to time: Double) -> Bool {
        guard isRunning else { return false }
        let raw = ((time - start) * Self.rate + 0.0001).rounded(.down)
        guard raw.isFinite else { return false }
        let due = 1 + Int(max(0, min(Double(Int.max - 2), raw)))
        guard due > steps else { return false }
        while steps < due, isRunning {
            model.stepCount(&counts)
            steps += 1
        }
        return true
    }
}

public struct PieChartHover {
    public private(set) var ids: [String] = []
    public private(set) var frames = 1
    private var selection: [Double] = []
    private var shrinks: [Double] = []
    private var start = 0.0

    public init() {}

    public func frame(at time: Double) -> Int {
        guard frames > 1 else { return 0 }
        let raw = ((time - start) * LoomPieChartSimulation.hoverRate + 0.0001).rounded(.down)
        guard raw.isFinite else { return raw > 0 ? frames - 1 : 0 }
        return Int(max(0, min(Double(frames - 1), raw)))
    }

    public func isRunning(at time: Double) -> Bool {
        frames > 1 && time < start + Double(frames - 1) / LoomPieChartSimulation.hoverRate
    }

    public func shrink(_ index: Int, frame: Int) -> CGFloat { index < ids.count ? CGFloat(shrinks[frame * ids.count + index]) : 0 }

    public mutating func retarget(_ ids: [String], selected: String?, at time: Double) {
        let row = frame(at: time) * self.ids.count
        let previous = Dictionary(self.ids.enumerated().map { ($0.element, row + $0.offset) }, uniquingKeysWith: { a, _ in a })
        let result = LoomPieChartSimulation.simulate(ids.map { previous[$0].map { selection[$0] } ?? 0 }, ids.map { previous[$0].map { shrinks[$0] } ?? 0 },
                                                     selected: selected.flatMap { ids.firstIndex(of: $0) })
        self.ids = ids
        (selection, shrinks, frames) = (result.selection, result.radius, result.count)
        start = time
    }

    public mutating func finish(at time: Double) { start = time - Double(frames) / LoomPieChartSimulation.hoverRate }
}

public struct PieChartLayout {
    public let size: CGSize
    public let strokeWidth: CGFloat

    public init(size: CGSize, strokeWidth: CGFloat) {
        self.size = size
        self.strokeWidth = strokeWidth
    }

    public static let initialAngle: CGFloat = .pi / 3
    public static let side: CGFloat = 200
    public let center = CGPoint(x: 100, y: 100)
    public var chartFrame: CGRect { CGRect(x: size.width / 2 - 100, y: size.height / 2 - 100, width: Self.side, height: Self.side) }
    public var innerRadius: CGFloat { min(size.width, size.height) / 5 }
    public var baseRadius: CGFloat { min(size.width, size.height) / 2 - strokeWidth - 8 }
    private let fontFraction = CGFloat.pi / 4

    public func radius(shrink: CGFloat, visibleCount: Int) -> CGFloat {
        max(innerRadius, visibleCount > 1 ? baseRadius - 5 * shrink : baseRadius)
    }

    public func sectors<Color, Badge, Particle>(_ model: PieChartModel<Color, Badge, Particle>, counting: [String: PieChartCount], shrink: (Int) -> CGFloat) -> (sectors: [PieChartSector], total: CGFloat) {
        let counts = model.items.map { model.shown($0, counting: counting) }
        let visible = counts.reduce(0) { $1 > 0 ? $0 + 1 : $0 }, total = counts.reduce(CGFloat(0)) { $1 > 0 ? $0 + CGFloat($1) : $0 }
        var sectors: [PieChartSector] = []
        var start = Self.initialAngle
        for (index, count) in counts.enumerated() where count > 0 {
            let end = start + 2 * .pi * (CGFloat(count) / total)
            sectors.append(PieChartSector(index: index, count: count, start: start, end: end, radius: radius(shrink: shrink(index), visibleCount: visible)))
            start = end
        }
        return (sectors, total)
    }

    public var totalLimit: CGFloat { innerRadius * 2 }

    public func totalFrame(_ total: CGSize) -> CGRect {
        CGRect(x: ((size.width - total.width) / 2).rounded(), y: ((size.height - total.height) / 2).rounded(), width: total.width, height: total.height)
    }

    private func offset(_ radius: CGFloat) -> CGFloat {
        let diagramRadius = radius - 5
        return diagramRadius / 2 + diagramRadius / 2 * (1 - fontFraction) + 15
    }

    public func percentage(_ count: Int, total: CGFloat) -> String? {
        let fraction = CGFloat(count) / total
        return fraction >= 0.04 && fraction != 1 ? "\(Int(CGFloat(count) * 100 / total))%" : nil
    }

    public func label(_ middle: CGFloat, _ r: CGFloat) -> (CGFloat, CGPoint) {
        let fontSize = (4 + (r / 7 - 4) * fontFraction).rounded(.down)
        let offset = offset(r)
        return (fontSize, CGPoint(x: center.x + cos(middle) * offset, y: center.y + sin(middle) * offset))
    }

    public func sector(at point: CGPoint, in sectors: [PieChartSector]) -> PieChartSector? {
        let dx = size.width / 2 - point.x, dy = size.height / 2 - point.y, distance = hypot(dx, dy)
        guard distance >= innerRadius, distance <= baseRadius else { return nil }
        let angle = atan2(dy, dx) + .pi, next = angle + 2 * .pi
        return sectors.first { angle >= $0.start && angle <= $0.end || next >= $0.start && next <= $0.end }
    }

    public func tooltipOrigin(_ sector: PieChartSector) -> CGPoint {
        let offset = offset(baseRadius)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let vector = CGPoint(x: cos(sector.middle), y: sin(sector.middle))
        return CGPoint(x: floor(vector.x * offset + center.x + vector.x * 5), y: floor(vector.y * offset + center.y + vector.y * 5))
    }
}

public enum PieChartShade {
    public static let brightness = 0.96
    public static let stops: [(place: Double, amount: Double)] = [(0.5, 1), (0.65, 0), (0.75, 0), (0.85, 0), (1, 1)]

    public static func amount(at place: Double) -> Double {
        guard let next = stops.firstIndex(where: { $0.place >= place }), next > 0 else { return 1 }
        let from = stops[next - 1], to = stops[next]
        return from.amount + (to.amount - from.amount) * (place - from.place) / (to.place - from.place)
    }
}

public enum PieChartParticles {
    public struct Life {
        public let velocity: CGFloat
        public let alpha: Float
        public let scale: CGFloat
        public var duration: TimeInterval { TimeInterval((110 - start) / velocity) }
        public var start: CGFloat { 0.4 * 105 }
    }

    public struct Track {
        public let direction: CGPoint
        public let cycle: [Life]
        public let total: TimeInterval

        init(direction: CGPoint, cycle: [Life]) {
            self.direction = direction
            self.cycle = cycle
            total = cycle.reduce(0) { $0 + $1.duration }
        }

        public func at(_ time: TimeInterval) -> (life: Life, distance: CGFloat) {
            var left = time.truncatingRemainder(dividingBy: total)
            if left < 0 { left += total }
            for life in cycle {
                if left < life.duration { return (life, life.start + life.velocity * CGFloat(left)) }
                left -= life.duration
            }
            return (cycle[0], cycle[0].start)
        }

        public func point(_ offset: CGFloat) -> CGPoint {
            CGPoint(x: 100 + direction.x * offset, y: 100 + direction.y * offset)
        }

        public func frames(_ body: (Life, CGPoint, CGPoint, Double, Double) -> Void) -> TimeInterval {
            var t: TimeInterval = 0
            for life in cycle {
                body(life, point(life.start), point(110), t / total, (t + life.duration) / total)
                t += life.duration
            }
            return total
        }
    }

    public static let count = 24
    public static let instances = 8
    public static let lives = 8
    public static let delay: TimeInterval = 0.37
    public static let lead: TimeInterval = 997

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            return z ^ (z >> 31)
        }
    }

    public static let tracks: [Track] = {
        var g = Seeded(state: 0x5049_4543_4841_5254)
        return (0..<count / instances).map { i in
            let angle = CGFloat(i) / CGFloat(count) * .pi * 2
            let cycle = (0..<lives).map { _ in
                Life(velocity: CGFloat.random(in: 20.0 ..< 40.0, using: &g), alpha: Float(CGFloat.random(in: 0.1 ..< 0.4, using: &g)), scale: CGFloat.random(in: 0.5 ... 1.0, using: &g) * 0.22)
            }
            return Track(direction: CGPoint(x: cos(angle), y: sin(angle)), cycle: cycle)
        }
    }()
}
