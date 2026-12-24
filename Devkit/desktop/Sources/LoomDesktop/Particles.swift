import Foundation
import LoomCore
#if os(Linux) || os(Windows)
import LoomUI
#endif

struct Spark: Equatable {
    var x = 0.0, y = 0.0, scale = 1.0, turn = 0.0
    var ink = Ink.clear
}

struct TurnedSparks {
    private struct Picture: Hashable {
        let id: UInt32
        let tint: UInt32?
        let detail: Double
    }

    private static let most = 1_048_576.0
    private var pictures: Set<Picture> = []
    private var pixels = 0.0

    mutating func takes(_ id: UInt32, _ tint: Ink?, _ detail: Double, _ size: CGSize, scale: Double) -> Bool {
        let picture = Picture(id: id, tint: tint?.packed, detail: detail)
        if pictures.contains(picture) { return true }
        let next = pixels + Double(size.width) * Double(size.height) * scale * scale
        guard next <= Self.most else { return false }
        pixels = next
        pictures.insert(picture)
        return true
    }
}

struct PausableTime {
    private(set) var now = 0.0
    private var delay = 0.0
    private var runs = true

    mutating func move(to time: Double, runs: Bool) {
        if runs && !self.runs { delay = time - now }
        if runs { now = time - delay }
        self.runs = runs
    }
}

final class Particles {
    private struct Random {
        private var state: UInt64

        init(_ seed: UInt64, _ cell: Int, _ number: Int) {
            state = seed ^ UInt64(cell) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(number)) &* 0xD1B5_4A32_D192_ED03
        }

        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }

        mutating func signed() -> Double { next() * 2 - 1 }
    }

    private struct Run {
        let from: Double
        let base: Double
        var length: Double
    }

    private struct Cell {
        var spec: LoomParticleCell
        var explicitInk: Ink?
        var longest: Double { spec.lifetime + spec.lifetimeRange }
    }

    static let most = 1500.0
    static let frame = 1.0 / 60
    private static let cells = 16
    private static let longest = 600.0
    static let bursts = 64

    private(set) var sparks: [Spark] = []
    private(set) var ranges: [Range<Int>] = []
    private(set) var names: [String] = []
    private(set) var sides: [Double] = []
    private(set) var tinted: [Bool] = []
    #if os(Linux) || os(Windows)
    private var sprite: LoomSpriteSimulation?
    private var spriteColors: [(at: Double, ink: Ink)] = []
    private var spriteID = ""
    private var previousTurn: Int?
    private var previousTime: Double?
    private var spriteTime = 0.0
    #endif
    private(set) var isSprite = false
    private(set) var additive = false
    private var cells: [Cell] = []
    private var keys: [(at: Double, ink: Ink)] = []
    private var runs: [Run] = []
    private var sources: [(at: Double, source: LoomParticles.Area)] = []
    var remembered: (runs: Int, sources: Int) { (runs.count, sources.count) }
    private var shape = Value.null
    private var paletteColors: [String: Ink] = [:]
    private var dark = false
    private var foreground: ColorRef?
    private var foregroundInk = Ink(1, 1, 1)
    private var playing = false
    private var since = 0.0
    private var clock = PausableTime()
    private var seed: UInt64 = 0
    private var duration: Double?
    private var form = "point", mode = "volume"

    static func of(_ e: Element) -> Particles {
        let particles = e.renderObject as? Particles ?? Particles()
        e.renderObject = particles
        return particles
    }

    private static func image(_ e: Element) -> String {
        e.kind == .particles ? e.style.image : ""
    }

    private static func seed(_ e: Element) -> UInt64 {
        e.style.id.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
    }

    private static func sample(_ keys: [(at: Double, ink: Ink)], _ t: Double) -> Ink {
        guard let first = keys.first, let last = keys.last else { return .clear }
        if t <= first.at { return first.ink }
        for i in 1..<keys.count where t <= keys[i].at {
            let a = keys[i - 1], b = keys[i]
            return b.at > a.at ? a.ink.mixed(b.ink, (t - a.at) / (b.at - a.at)) : b.ink
        }
        return last.ink
    }

    private func build(_ e: Element, _ palette: Palette) {
        let v = e.style.particles
        keys = LoomParticles.keyframes(v) {
            let ink = palette.ink($0, "white")
            return (ink.r, ink.g, ink.b, ink.a)
        }.map { (at: $0.time, ink: Ink($0.red, $0.green, $0.blue, $0.alpha)) }
        cells = LoomParticles.cells(v).prefix(Self.cells).map { value in
            var spec = LoomParticleCell(value, defaults: v, image: Self.image(e))
            spec.birthRate = max(0, spec.birthRate)
            spec.lifetime = min(max(0, spec.lifetime), Self.longest)
            spec.lifetimeRange = min(max(0, spec.lifetimeRange), Self.longest)
            return Cell(spec: spec, explicitInk: keys.isEmpty ? LoomParticleCell.color(value, defaults: v).map { palette.ink($0, "white") } : nil)
        }
        names = cells.map(\.spec.image)
        sides = cells.map(\.spec.size)
        duration = LoomParticles.duration(v).map { min($0, Self.longest) }
        let rate = LoomParticles.rateScale(cells.map(\.spec), limit: Self.most) { duration ?? $0.lifetime + $0.lifetimeRange }
        for i in cells.indices { cells[i].spec.birthRate *= rate }
        form = LoomParticles.field(v, "shape")?.text ?? "point"
        mode = LoomParticles.field(v, "mode")?.text ?? "volume"
        seed = Self.seed(e)
    }

    private func place(_ r: inout Random, in area: LoomParticles.Area) -> CGPoint {
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: area.center.x + CGFloat(x) * area.size.width, y: area.center.y + CGFloat(y) * area.size.height)
        }
        switch form {
        case "line":
            return point(mode == "points" ? (r.next() < 0.5 ? -0.5 : 0.5) : r.next() - 0.5, 0)
        case "rectangle", "cuboid":
            switch mode {
            case "points": return point(r.next() < 0.5 ? -0.5 : 0.5, r.next() < 0.5 ? -0.5 : 0.5)
            case "outline":
                let t = r.next() * 4, u = t - t.rounded(.down) - 0.5
                switch Int(t) {
                case 0: return point(u, -0.5)
                case 1: return point(0.5, u)
                case 2: return point(-u, 0.5)
                default: return point(-0.5, -u)
                }
            default: return point(r.next() - 0.5, r.next() - 0.5)
            }
        case "circle", "sphere":
            let angle = mode == "points" ? (r.next() * 4).rounded(.down) * .pi / 2 : r.next() * 2 * .pi
            let fraction = mode == "points" || mode == "outline" ? 1 : r.next().squareRoot()
            return area.circle(angle: CGFloat(angle), fraction: CGFloat(fraction))
        default:
            return area.center
        }
    }

    private func move(to source: LoomParticles.Area, at elapsed: Double, longest: Double) {
        while let last = sources.last, last.at > elapsed { sources.removeLast() }
        if sources.count > 1 {
            let expired = sources.dropFirst().prefix { $0.at <= elapsed - longest }.count
            sources.removeFirst(max(expired, sources.count - Int(Self.most) + 1, 0))
        }
        guard sources.last?.source != source else { return }
        if let last = sources.last, !cells.contains(where: { (last.at * $0.spec.birthRate).rounded(.up) < elapsed * $0.spec.birthRate }) {
            sources.removeLast()
        }
        sources.append((elapsed, source))
    }

    #if os(Linux) || os(Windows)
    private func updateSprite(_ e: Element, _ palette: Palette, _ time: Double, _ size: CGSize, _ now: Value, limit: Int, active: Bool, turn: Int) -> Bool {
        let restart = sprite?.limit != limit || now != shape || spriteID != e.style.id || time < since || palette.isDark != dark
        if restart || palette.colors != paletteColors || foreground != e.style.foreground {
            let next = LoomSpriteSimulation(e, seed: Self.seed(e), limit: limit)
            let colors = next.colors.map { palette.ink($0, "white") }
            if restart || colors != spriteColors.map(\.ink) {
                sprite = next
                spriteID = e.style.id
                shape = now
                names = [next.texture]
                sides = [next.size]
                additive = next.isAdditive
                spriteColors = Array(zip(next.times, colors))
                spriteTime = 0
                previousTime = nil
            }
            dark = palette.isDark
            paletteColors = palette.colors
            foreground = e.style.foreground
        }
        since = time
        if active, let previousTime, let previousTurn, turn == previousTurn || turn == previousTurn &+ 1 {
            spriteTime += time - previousTime
        }
        previousTime = active ? time : nil
        previousTurn = turn
        let more = sprite?.update(e.style.particles, at: spriteTime, in: size) { sample in
            let ink = Self.sample(spriteColors, sample.progress).faded(sample.alpha)
            guard ink.a > 0.001 else { return }
            sparks.append(Spark(x: sample.position.x, y: sample.position.y, scale: sample.scale, turn: sample.rotation, ink: ink))
        }
        ranges.append(sparks.indices)
        tinted.append(spriteColors.contains { $0.ink.opaque(1) != Ink(1, 1, 1) })
        return active && more == true
    }
    #endif

    func update(_ e: Element, _ palette: Palette, _ time: Double, in size: CGSize, limit: Int? = nil, active: Bool = true, seen: Bool = true, turn: Int = 0) -> Bool {
        sparks.removeAll(keepingCapacity: true)
        ranges.removeAll(keepingCapacity: true)
        tinted.removeAll(keepingCapacity: true)
        let v = e.style.particles, now: Value = .list([LoomParticles.unplaced(v), .string(Self.image(e))])
        let native = LoomParticles.usesSpriteKit(e)
        #if os(Linux) || os(Windows)
        if native, !Self.image(e).hasSuffix(".sks"), LoomParticles.field(v, "image")?.text.hasSuffix(".sks") != true {
            guard time.isFinite else { return false }
            isSprite = true
            return updateSprite(e, palette, time, size, now, limit: limit ?? Int(Self.most), active: active && seen, turn: turn)
        }
        sprite = nil
        #endif
        isSprite = false
        additive = false
        guard !native else {
            Log.note("particles with SpriteKit")
            shape = .null
            return false
        }
        clock.move(to: time, runs: active)
        let time = clock.now
        let restart = now != shape || time < since
        let rebuild = restart || palette.isDark != dark || palette.colors != paletteColors
        if rebuild { build(e, palette) }
        let color = e.style.foreground
        if (rebuild || color != foreground), cells.contains(where: { $0.explicitInk == nil && keys.isEmpty }) {
            foregroundInk = palette.ink(color, "white")
        }
        shape = now
        paletteColors = palette.colors
        dark = palette.isDark
        foreground = color
        if restart {
            since = time
            runs = []
            sources = []
            playing = false
        }
        let play = LoomParticles.isPlaying(v)
        if play && !playing {
            runs.append(Run(from: time, base: runs.last.map { $0.base + $0.length } ?? 0, length: duration ?? .infinity))
        } else if !play && playing, let last = runs.indices.last {
            runs[last].length = min(runs[last].length, time - runs[last].from)
        }
        playing = play
        let longest = cells.map(\.longest).max() ?? 0
        while runs.count > 1, let first = runs.first, runs.count > Self.bursts || first.from + first.length < time - longest { runs.removeFirst() }
        let elapsed = runs.last.map { $0.base + min($0.length, time - $0.from) } ?? 0
        move(to: LoomParticles.area(v, in: size), at: elapsed, longest: longest)
        var alive = false
        for (index, cell) in cells.enumerated() {
            let spec = cell.spec, baseInk = cell.explicitInk ?? foregroundInk, inks = keys.isEmpty ? [baseInk] : keys.map(\.ink)
            tinted.append(keys.isEmpty && spec.colorRange != 0 || inks.contains { $0.opaque(1) != Ink(1, 1, 1) })
            let first = sparks.count
            var position = 0
            for run in runs where spec.birthRate > 0 {
                let end = min(run.length, time - run.from), begin = max(0, time - run.from - cell.longest)
                guard end >= begin else { continue }
                let low = Int(((run.base + begin) * spec.birthRate).rounded(.up)), high = Int(((run.base + end) * spec.birthRate).rounded(.down))
                guard low <= high else { continue }
                for number in low...high {
                    guard sparks.count < Int(Self.most) else { break }
                    let birth = Double(number) / spec.birthRate
                    let born = birth - run.base
                    let age = time - run.from - born
                    var r = Random(seed, index, number)
                    let life = max(0.01, spec.lifetime + spec.lifetimeRange * r.signed())
                    guard born < run.length, age >= 0, age < life else { continue }
                    alive = true
                    let speed = spec.velocity + spec.velocityRange * r.signed(), angle = spec.direction + spec.emissionRange * r.signed()
                    while position + 1 < sources.count, sources[position + 1].at <= birth { position += 1 }
                    let spot = place(&r, in: sources[position].source)
                    let turn = (spec.spin + spec.spinRange * r.signed()) * age
                    let scale = spec.scale + spec.scaleRange * r.signed() + spec.scaleSpeed * age
                    var ink = Self.sample(keys, age / life)
                    if keys.isEmpty {
                        func unit(_ d: Double) -> Double { min(max(d, 0), 1) }
                        let spread = spec.colorRange
                        ink = Ink(unit(baseInk.r + spread * r.signed()), unit(baseInk.g + spread * r.signed()), unit(baseInk.b + spread * r.signed()),
                                  unit(baseInk.a + spec.alphaRange * r.signed() + spec.alphaSpeed * age))
                    }
                    guard scale > 0, ink.a > 0.001 else { continue }
                    sparks.append(Spark(x: Double(spot.x) + cos(angle) * speed * age + spec.xAcceleration * age * age / 2,
                                        y: Double(spot.y) + sin(angle) * speed * age + spec.yAcceleration * age * age / 2, scale: scale, turn: turn, ink: ink))
                }
            }
            ranges.append(first..<sparks.count)
        }
        let emitting = playing && cells.contains { $0.spec.birthRate > 0 } && runs.last.map { time < $0.from + $0.length } == true
        return active && (emitting || alive)
    }
}

final class ParticleOverlay {
    weak var owner: Element?
    var turn = 0
    var dust: MediaDust?
    var particles: Particles?

    init(_ owner: Element) { self.owner = owner }
}
