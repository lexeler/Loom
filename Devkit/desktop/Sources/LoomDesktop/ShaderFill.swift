import CLoomHost
import Foundation
import LoomCore

enum ShaderFill: String {
    case gradient, aurora, meshGradient, blob

    init?(_ shader: Value) {
        guard case let .record(fields) = shader, fields["fill"]?.isTruthy == true, fields["instances"] ?? .null == .null,
              let name = fields["value"]?.asString else { return nil }
        self.init(rawValue: name)
        #if os(Android)
        if raster != nil { return nil }
        #endif
    }

    static func hasPasses(_ shader: Value) -> Bool {
        guard case let .record(fields) = shader, fields["fill"]?.isTruthy == true else { return false }
        return fields["passes"]?.asList?.isEmpty == false
    }

    fileprivate var raster: UInt32? {
        switch self {
        case .gradient: return 0
        case .aurora: return 1
        case .meshGradient: return 2
        case .blob: return nil
        }
    }
}

#if !os(Android)
private extension LoomShaderPass {
    func blur() {
        let band = within ?? .zero
        loom_fill_pass(radius, radiusY, blurFlags, band.x, band.y, band.z, band.w, scale, scaleY)
    }
}
#endif

struct ShaderArguments: Blended {
    static let unlimited = Double(Float.greatestFiniteMagnitude)

    private(set) var values = [SIMD4<Float>](repeating: .zero, count: 8)

    init(_ list: [Value], _ palette: Palette, limit: Double = 1e6) {
        func number(_ value: Value) -> Float { value.clampedFloat(in: -limit...limit) ?? 0 }
        for (i, value) in list.prefix(values.count).enumerated() {
            switch value {
            case .int, .double, .bool: values[i].x = number(value)
            case let .list(items): for (j, item) in items.prefix(4).enumerated() { values[i][j] = number(item) }
            case .string:
                let ink = palette.ink(ColorRef(value), "clear")
                values[i] = SIMD4(Float(ink.r), Float(ink.g), Float(ink.b), Float(ink.a))
            default: break
            }
        }
    }

    init(_ plan: AlphaMorphologyPlan, _ ink: Ink) {
        values[0] = SIMD4(Float(plan.radius), Float(plan.blur), Float(plan.threshold?.gain ?? 1), Float(plan.threshold?.bias ?? 0))
        values[1] = SIMD4(Float(ink.r), Float(ink.g), Float(ink.b), Float(ink.a))
        values[2].x = plan.invert ? 1 : 0
    }

    func lit(_ light: PointerTilts.Light?) -> Self {
        guard let light else { return self }
        var shown = self
        shown.values[light.index] = light.value
        return shown
    }

    func blended(_ to: Self, _ t: Double) -> Self {
        var shown = self
        for i in values.indices { shown.values[i] += (to.values[i] - values[i]) * Float(t) }
        return shown
    }

    func ink(_ index: Int) -> Ink? {
        let v = values[index]
        return v.w > 0 ? Ink(Double(v.x), Double(v.y), Double(v.z), Double(v.w)) : nil
    }
}

private final class FillMotion {
    private struct Passes: Blended {
        let values: [LoomShaderPass]

        func blended(_ to: Self, _ t: Double) -> Self {
            Passes(values: LoomShaderPass.mix(values, to.values, Float(t)))
        }
    }

    private var link: ElementLink?
    private var turn = 0
    private var shader: String?
    private var arguments: Track<ShaderArguments>
    private var passes: Track<Passes>

    init(_ args: ShaderArguments, _ chain: [LoomShaderPass]) {
        arguments = Track(args)
        passes = Track(Passes(values: chain))
    }

    func sample(_ fill: String, _ e: Element, _ painter: Painter, tween: Bool, args: inout ShaderArguments, chain: inout [LoomShaderPass]) -> Bool {
        let follows = link === e.link && shader == fill && (turn == painter.turn || turn &+ 1 == painter.turn)
        link = e.link
        turn = painter.turn
        shader = fill
        if !follows || painter.reducesMotion {
            arguments = Track(args)
            passes = Track(Passes(values: chain))
            return false
        }
        let now = painter.animations.clock(e, at: painter.time + painter.animations.lag)
        let tail = painter.animations.trail(e, now)
        let curve = painter.animations.curves(e.style).dress
        let shape = passes.target.values
        let matches = shape.count == chain.count && zip(shape, chain).allSatisfy { $0.sameShape($1) }
        args = arguments.aim(args, tween ? curve : nil, at: now, tail: tail)
        chain = passes.aim(Passes(values: chain), matches ? curve : nil, at: now, tail: tail).values
        if painter.animations.lag != 0 {
            let delayed = painter.animations.clock(e, at: painter.time)
            args = arguments.value(at: delayed)
            chain = passes.value(at: delayed).values
        }
        return (arguments.running || passes.running) && !painter.animations.stands(e)
    }
}

final class ShaderTime {
    private var last: Double?
    private var configuration = Value.null
    private var spec: LoomShaderClock?
    private var clock: LoomShaderClockState?
    private(set) var seconds = 0.0
    fileprivate var fillMotion: FillMotion?

    static func of(_ e: Element) -> ShaderTime {
        if let known = e.renderObject as? ShaderTime { return known }
        let made = ShaderTime()
        e.renderObject = made
        return made
    }

    func sample(_ value: Value, running: Bool, in painter: Painter, start: Double = -.infinity, end: Double = .infinity) -> Bool {
        guard running else {
            last = nil
            return false
        }
        if configuration != value {
            configuration = value
            spec = LoomShaderClock(value)
            if spec == nil || spec?.name != clock?.name || spec?.anchor != nil { clock = nil }
        }
        guard let spec else {
            seconds += max(0, painter.time - (last ?? painter.time))
            last = painter.time
            return seconds < end
        }
        last = nil
        if let anchor = spec.anchor {
            seconds = anchor.time(at: painter.media)
            return seconds < end || anchor.hasPendingTransition(at: painter.media)
        }
        let clock = self.clock ?? LoomShaderClockState.make(spec, view: painter)
        self.clock = clock
        seconds = clock.sample(spec, at: painter.time, frame: painter.turn)
        guard spec.speed != 0 else { return false }
        if spec.speed < 0 ? seconds >= start : seconds < end { return true }
        return clock.isBoosting(at: painter.time)
    }
}

private extension Radii {
    func hold(_ p: CGPoint, in size: CGSize) -> CGPoint {
        let w = Double(size.width) / 2, h = Double(size.height) / 2, x = Double(p.x) - w, y = Double(p.y) - h
        let far = hypot(x, y)
        guard far > 0 else { return p }
        let radius = y < 0 ? (x < 0 ? tl : tr) : (x < 0 ? bl : br), dx = abs(x) / far, dy = abs(y) / far, cx = w - radius, cy = h - radius
        var edge = min(w / dx, h / dy)
        if edge * dx > cx, edge * dy > cy {
            let along = dx * cx + dy * cy
            edge = along + max(0, along * along - cx * cx - cy * cy + radius * radius).squareRoot()
        }
        return edge < far ? CGPoint(x: w + x / far * edge, y: h + y / far * edge) : p
    }
}

struct ShaderBlob {
    let ink: Ink
    let layers: Int
    private let seed: Float
    private let knots: Int
    private let radius: Float
    private let wave: Float
    private let inset: Float
    private let alpha: Double

    init(_ arguments: ShaderArguments) {
        func positive(_ value: Float, _ fallback: Float) -> Float { value > 0 ? value : fallback }
        let shape = arguments.values[1], stack = arguments.values[2]
        ink = arguments.ink(0) ?? Ink(1, 1, 1)
        seed = shape.x
        knots = min(32, max(3, Int(positive(shape.y, 12))))
        radius = positive(shape.z, 0.45)
        wave = positive(shape.w, 0.05)
        layers = min(4, max(1, Int(positive(stack.x, 2))))
        inset = positive(stack.y, 0.1)
        alpha = Double(min(1, positive(stack.z, 0.35)))
    }

    private func random(_ salt: Float) -> Float {
        let x = sin(seed * 12.9898 + salt * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }

    private func reaches(_ layer: Int, _ time: Float) -> [Float] {
        let waves = (0..<3).map { i in
            let salt = Float(layer * 16 + i)
            return (height: (0.1 + 0.2 * random(salt)) * 0.3, pace: 2 / ((0.4 + 0.1 * random(salt + 8)) * 0.3))
        }
        return (0..<knots).map { knot in
            radius + wave * waves.reduce(0) { $0 + $1.height * sin($1.pace * Float(knot) + 0.3 * $1.pace * time) }
        }
    }

    private func lengths(_ layer: Int, _ steps: Int, _ time: Float) -> [Double] {
        let scale = max(0, 1 - Float(layer) * inset), reaches = reaches(layer, time)
        return (0..<knots * steps).map { i in
            let knot = i / steps, t = Float(i % steps) / Float(steps)
            func reach(_ offset: Int) -> Float { reaches[(knot + offset + knots) % knots] }
            let (a, b, c, d) = (reach(-1), reach(0), reach(1), reach(2))
            let bend = 2 * a - 5 * b + 4 * c - d, twist = 3 * b - a - 3 * c + d
            return Double(max(0, b + 0.5 * t * (c - a + t * (bend + t * twist))) * scale)
        }
    }

    func outlines(in size: CGSize, _ radii: Radii = Radii(), at time: Float) -> [[CGPoint]] {
        let detail: CGFloat = radii.isZero ? 7 : 28
        let steps = max(4, Int(min(512, detail * max(size.width, size.height).squareRoot()) / CGFloat(knots)))
        var lengths = (0..<layers).map { self.lengths($0, steps, time) }
        for i in 0..<knots * steps {
            for (depth, length) in lengths.map({ $0[i] }).sorted(by: >).enumerated() { lengths[depth][i] = length }
        }
        return lengths.filter { $0.contains { $0 > 0 } }.map { lengths in
            lengths.enumerated().map { i, length in
                let angle = 2 * Double.pi * Double(i) / Double(knots * steps)
                let point = CGPoint(x: size.width * CGFloat(0.5 + length * cos(angle)), y: size.height * CGFloat(0.5 - length * sin(angle)))
                return radii.isZero ? point : radii.hold(point, in: size)
            }
        }
    }

    func opacity(_ depth: Int, _ opacity: Double) -> Double {
        func covered(_ layers: Int) -> Double { ink.a * opacity * (1 - pow(1 - alpha, Double(layers))) }
        let below = covered(depth)
        return below < 1 ? (covered(depth + 1) - below) / (1 - below) : 0
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii, at time: Float) {
        c.clipping(bounds, Radii()) { c in
            for (depth, points) in outlines(in: bounds.size, radii, at: time).enumerated() {
                loom_path_begin()
                c.move(Double(points[0].x), Double(points[0].y))
                for p in points.dropFirst() { c.line(Double(p.x), Double(p.y)) }
                loom_path_close()
                loom_path_fill(ink.opaque(opacity(depth, c.alpha)).packed, false)
            }
        }
    }
}

extension Canvas {
    fileprivate func softened(by passes: [LoomShaderPass], _ rect: CGRect, _ radii: Radii, _ paint: (Canvas, Radii) -> Void) {
        #if !os(Android)
        let whole = t.area(rect), (shown, corners) = shaped(rect, radii)
        if !passes.isEmpty, shown.width > 0, shown.height > 0 {
            loom_fill_begin(Float(whole.left), Float(whole.top), Float(whole.width), Float(whole.height))
            var source = self
            source.clips = []
            source.alpha = 1
            paint(source, Radii())
            for pass in passes { pass.blur() }
            if loom_fill_end(Float(shown.left), Float(shown.top), Float(shown.width), Float(shown.height),
                             Float(corners.tl), Float(corners.tr), Float(corners.br), Float(corners.bl), Float(alpha),
                             Float(rect.width), Float(rect.height)) { return }
        }
        #endif
        paint(self, radii)
    }

    fileprivate func shader(_ kind: UInt32?, _ arguments: ShaderArguments, at time: Float, _ rect: CGRect, _ radii: Radii, passes: [LoomShaderPass] = []) -> Bool {
        let whole = t.area(rect), scaled = radii.isZero ? radii : radii.map { $0 * t.magnitude }
        guard whole.width > 0, whole.height > 0 else { return true }
        func paint(_ shown: Area, _ corners: Radii, opacity: Double) -> Bool {
            guard shown.width > 0, shown.height > 0 else { return true }
            #if !os(Android)
            if !passes.isEmpty {
                loom_fill_begin(Float(whole.left), Float(whole.top), Float(whole.width), Float(whole.height))
                var source = self
                source.clips = []
                source.alpha = 1
                let ready = source.shader(kind, arguments, at: time, rect, Radii())
                for pass in passes { pass.blur() }
                if loom_fill_end(Float(shown.left), Float(shown.top), Float(shown.width), Float(shown.height),
                                 Float(corners.tl), Float(corners.tr), Float(corners.br), Float(corners.bl), Float(opacity),
                                 Float(rect.width), Float(rect.height)) { return ready }
            }
            #endif
            guard let kind else {
                ShaderBlob(arguments).paint(self, rect, radii, at: time)
                return true
            }
            for v in arguments.values { loom_shader_argument(v.x, v.y, v.z, v.w) }
            return loom_shader_paint(kind, time, Float(shown.left), Float(shown.top), Float(shown.width), Float(shown.height),
                                     Float(whole.left), Float(whole.top), Float(whole.width), Float(whole.height),
                                     Float(corners.tl), Float(corners.tr), Float(corners.br), Float(corners.bl), Float(opacity))
        }
        guard !clips.isEmpty, kind != nil || !passes.isEmpty else { return paint(whole, scaled, opacity: alpha) }
        let wholePixels = pixels(whole)
        let cut = clips.reduce((rect: wholePixels, radii: scaled.map { $0 * scale }, isExact: true)) { shape, clip in
            let next = clip.quad(shape.rect, shape.radii)
            return (next.rect, next.radii, shape.isExact && next.isExact)
        }
        guard cut.rect.width > 0, cut.rect.height > 0 else { return true }
        if cut.isExact {
            return paint(cut.rect == wholePixels ? whole : points(cut.rect), cut.radii.map { $0 / scale }, opacity: alpha)
        }
        if loom_turn_begin() {
            let painted = paint(whole, scaled, opacity: 1)
            for clip in clips {
                let area = points(clip.rect), r = clip.radii.map { $0 / scale }
                loom_turn_clip(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(r.tl), Float(r.tr), Float(r.br), Float(r.bl))
            }
            if loom_turn_end(1, 0, 0, 1, 0, 0, Float(alpha)) { return painted }
        }
        return paint(cut.rect == wholePixels ? whole : points(cut.rect), cut.radii.map { $0 / scale }, opacity: alpha)
    }
}

extension Painter {
    func fillInstances(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, in visible: Area) -> Bool {
        guard case let .record(fields) = e.style.shader else { return false }
        let name = fields["value"]?.text ?? ""
        guard LoomShaderCode.instanced.contains(name), fields["fill"]?.isTruthy == true, fields["instances"]?.asList != nil,
              e.style.mask.fields?["image"] == nil else {
            if fields["fill"]?.isTruthy == true, fields["instances"] ?? .null == .null, e.style.mask.fields?["image"] == nil, portableFills.draws(name) {
                return portable(name, fields, e, c, bounds, radii, in: visible)
            }
            if fields["fill"]?.isTruthy == true, let place = fields["place"]?.asString, e.style.mask.fields?["image"] == nil, portableFills.places(name, with: place) {
                return portable(name, fields, e, c, bounds, radii, in: visible, place: place)
            }
            if name != "identity", ShaderEffect(e) == nil { Log.note("no drawing for shader \(name)") }
            return false
        }
        guard !c.t.area(bounds).shared(visible).isEmpty else { return false }
        let batch = e.renderObject as? ShaderInstances ?? ShaderInstances()
        e.renderObject = batch
        return batch.draw(e, fields, self, c, bounds, radii)
    }

    func fill(_ shader: ShaderFill, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, in visible: Area) -> Bool {
        guard case let .record(fields) = e.style.shader, !c.t.area(bounds).shared(visible).isEmpty else { return false }
        if let name = fields["value"]?.text, fields["instances"] ?? .null == .null, portableFills.draws(name) { return portable(name, fields, e, c, bounds, radii, in: visible) }
        let animated = shader != .gradient && !reducesMotion && fields["animated"]?.isTruthy == true, time = ShaderTime.of(e)
        let moving = time.sample(fields["clock"] ?? .null, running: animated, in: self)
        let still = fields["still"]?.isTruthy == true && fields["animated"]?.isTruthy != true
        let seconds = still ? 0 : Float(time.seconds.truncatingRemainder(dividingBy: 3600))
        var arguments = ShaderArguments(fields["args"]?.asList ?? [], palette, limit: trusted ? 1e6 : Double(LoomShaderCode.maxUntrustedArgument))
        var passes = ShaderEffect.passes(of: e.style.shader) ?? []
        let tween = fields["animatesArgs"]?.isTruthy == true
        var transitioning = false
        if tween || !passes.isEmpty {
            let motion = time.fillMotion ?? FillMotion(arguments, passes)
            time.fillMotion = motion
            transitioning = motion.sample(shader.rawValue, e, self, tween: tween, args: &arguments, chain: &passes)
            passes.removeAll { max($0.radius, $0.radiusY) * Float(c.scale) <= 0.01 }
        } else {
            time.fillMotion = nil
        }
        return !c.shader(shader.raster, arguments.lit(tilts.light(e)), at: seconds, bounds, radii, passes: passes) || moving || transitioning
    }

    private func portable(_ name: String, _ fields: LoomRecord, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, in visible: Area, place: String? = nil) -> Bool {
        guard !c.t.area(bounds).shared(visible).isEmpty else { return false }
        let animated = !reducesMotion && fields["animated"]?.isTruthy == true, time = ShaderTime.of(e)
        let moving = time.sample(fields["clock"] ?? .null, running: animated, in: self)
        let light = tilts.light(e), changes = animated || light?.moving == true
        let arguments = ShaderArguments(fields["args"]?.asList ?? [], palette, limit: trusted ? ShaderArguments.unlimited : Double(LoomShaderCode.maxUntrustedArgument)).lit(light)
        let seconds = Float(time.seconds.truncatingRemainder(dividingBy: 3600)), magnitude = Double(c.t.magnitude * c.scale)
        guard place != nil || fields["passes"] ?? .null == .null && fields["textures"] ?? .null == .null else {
            return chained(name, fields, e, c, bounds, radii, arguments, light, at: seconds, animated: changes) || moving
        }
        let limit = Double(trusted ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances)
        let count = Int(max(0, min(limit, fields["instances"]?.asDouble ?? 0)))
        let drawn = if let place { portableFills.placed(name, place: place, count: count, for: e, size: bounds.size, magnitude: magnitude, arguments: arguments, time: seconds, moving: changes, turn: turn) }
            else { portableFills.picture(name, for: e, size: bounds.size, magnitude: magnitude, arguments: arguments, time: seconds, moving: changes, turn: turn) }
        guard let picture = drawn else { return false }
        c.pixels(picture.bgra, width: picture.width, bounds, picture: bounds, radii)
        return moving
    }

    func passes(_ value: Value) -> [LoomShaderPass] {
        guard value != .null else { return [] }
        let limit = ShaderArguments.unlimited
        let list = LoomShaderPass.list(value, trusted: trusted) { values in
            ShaderArguments(values, palette, limit: limit).values.prefix(values.count).flatMap { [$0.x, $0.y, $0.z, $0.w] }
        }
        return (list ?? []).filter { pass in
            guard let name = pass.name else { return true }
            return portableFills.shaders[name].map { $0.isEffect || $0.kind == .fill } ?? false
        }
    }

    private func losesBlend(_ e: Element, _ c: Canvas) -> Bool {
        var node: Element? = e
        while let x = node, Blend(x.style.blend) == nil { node = x.parent }
        return node != nil && c.mixing !== node
    }

    private func chained(_ name: String, _ fields: LoomRecord, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ target: ShaderArguments, _ light: PointerTilts.Light?, at seconds: Float, animated: Bool) -> Bool {
        var arguments = target, passes = passes(fields["passes"] ?? .null), transitioning = false
        let time = ShaderTime.of(e)
        if passes.contains(where: { $0.name != nil }), losesBlend(e, c) { passes = [] }
        if passes.isEmpty {
            time.fillMotion = nil
        } else {
            let motion = time.fillMotion ?? FillMotion(arguments, passes)
            time.fillMotion = motion
            transitioning = motion.sample(name, e, self, tween: false, args: &arguments, chain: &passes)
            if let light { _ = LoomShaderPass.inject(light.value, into: &passes) }
            passes.removeAll { $0.name == nil && max($0.radius, $0.radiusY) * Float(c.scale) <= 0.01 }
        }
        let own = passes.lastIndex { $0.name != nil }.map { $0 + 1 } ?? 0, size = bounds.size, magnitude = Double(c.t.magnitude * c.scale), moving = animated || transitioning
        let inputs = portableFills.textures.bind(fields["textures"] ?? .null, for: e, size: size, magnitude: magnitude, in: self)
        portableFills.drawsOneFrame = GlassHost.capturing
        let turns = moving || portableFills.textures.movesPictures
        let bgra: [UInt8], width: Int
        if own > 0 {
            guard let made = portableFills.chain(name, Array(passes[..<own]), for: e, size: size, magnitude: magnitude, arguments: arguments.lit(light), inputs: inputs, time: seconds, moving: turns, loading: portableFills.textures.isLoading, now: self.time, turn: turn) else { return false }
            (bgra, width) = (made.bgra, made.width)
            if let wait = made.wait { again(wait) }
        } else {
            guard let made = portableFills.picture(name, for: e, size: size, magnitude: magnitude, arguments: arguments.lit(light), inputs: inputs, time: seconds, moving: moving, turn: turn) else { return false }
            (bgra, width) = made
        }
        c.softened(by: Array(passes[own...]), bounds, radii) { c, radii in c.pixels(bgra, width: width, bounds, picture: bounds, radii) }
        return transitioning
    }
}
