import CLoomHost
import Foundation
import LoomCore

struct InstanceAsset {
    let name: String
    let columns: Int
    let rows: Int
    let linear: Bool

    init?(_ fields: LoomRecord) {
        guard case let .string(asset)? = fields["asset"], !asset.isEmpty, asset.utf8.count <= 200,
              fields["glyphs"] == nil, fields["noise"] == nil, fields["values"] == nil, fields["element"] == nil,
              fields["wrap"] ?? "clamp" == "clamp" else { return nil }
        name = asset
        switch fields["filter"] ?? "linear" {
        case "linear": linear = true
        case "nearest": linear = false
        default: return nil
        }
        if let grid = fields["grid"] {
            guard let list = grid.asList, list.count == 2,
                  let c = list[0].asDouble.flatMap(Int.init(exactly:)), let r = list[1].asDouble.flatMap(Int.init(exactly:)),
                  let layout = LoomShaderInstanceGrid(columns: c, rows: r) else { return nil }
            columns = layout.columns
            rows = layout.rows
        } else {
            columns = 1
            rows = 1
        }
    }
}

struct InstanceImage: Hashable {
    let id: UInt32
    let stamp: UInt32

    init(_ id: UInt32) {
        self.id = id
        stamp = loom_image_keep(id)
    }

    var area: Int? {
        let w = Int(loom_image_width(id)), h = Int(loom_image_height(id))
        return InstanceTexture.accepts(width: w, height: h) ? w * h : nil
    }

    func pixels() -> InstancePixels? {
        guard let area else { return nil }
        var pixels = [UInt8](repeating: 0, count: area * 4)
        guard loom_image_copy(id, &pixels, pixels.count) else { return nil }
        return InstancePixels(width: Int(loom_image_width(id)), height: Int(loom_image_height(id)), bgra: pixels)
    }
}

final class ShaderInstances {
    private var link: ElementLink?
    private var turn = 0
    private var stamp: UInt32?
    private var trusted = false
    private var own = false
    private var targets: [LoomShaderInstanceSpec] = []
    private var glyphs: LoomGlyphAtlasSpec?
    private var asset: InstanceAsset?
    private lazy var clock = ShaderTime()
    private var names = Set<String>()
    private var previous = 0.0
    private var springEnd = Double.infinity
    private let motion = LoomInstanceMotion()

    private func instances(_ fields: LoomRecord) -> [LoomShaderInstanceSpec] {
        glyphs = nil
        asset = nil
        names.removeAll()
        let name = own ? nil : fields["value"]?.asString
        if let textures = fields["textures"] {
            guard trusted, let inputs = textures.asList, inputs.count <= (own ? 2 : 1) else { return [] }
            if own {
                if case let .record(input)? = inputs.first {
                    if input["glyphs"] == nil { asset = InstanceAsset(input) } else { glyphs = Self.glyphs(input) }
                }
            } else if let value = inputs.first {
                guard name != "quad", case let .record(input) = value else { return [] }
                if name == "atlas", input["glyphs"] != nil {
                    guard let spec = Self.glyphs(input) else { return [] }
                    glyphs = spec
                    names = Set(spec.glyphs)
                } else {
                    guard let image = InstanceAsset(input) else { return [] }
                    asset = image
                }
            }
        }
        if name == "atlas", asset == nil, glyphs == nil { return [] }
        let limit = trusted ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances
        return LoomShaderInstanceSpec.list(fields["instances"] ?? .null, limit: limit) ?? []
    }

    private static func glyphs(_ input: LoomRecord) -> LoomGlyphAtlasSpec? {
        guard input["filter"] ?? "linear" == "linear", input["wrap"] ?? "clamp" == "clamp" else { return nil }
        return LoomGlyphAtlasSpec(input)
    }

    private func update(_ e: Element, _ fields: LoomRecord, _ painter: Painter) {
        let now = painter.animations.clock(e, at: painter.time + painter.animations.lag)
        let follows = link === e.link && (turn == painter.turn || turn &+ 1 == painter.turn)
        turn = painter.turn
        let changed = !follows || trusted != painter.trusted
        let reset = changed || painter.reducesMotion
        if !reset, motion.isMoving, now > previous {
            if now >= springEnd { motion.retarget(old: [], new: targets, curve: nil) }
            else { motion.step(now - previous) }
            previous = now
        }
        guard stamp != e.styleStamp || changed || reset && motion.isMoving else { return }
        link = e.link
        stamp = e.styleStamp
        trusted = painter.trusted
        own = painter.portableFills.instances(fields["value"]?.asString ?? "")
        let items = instances(fields)
        guard items != targets || reset && motion.isMoving else { return }
        var curve = reset ? nil : painter.animations.curves(e.style).dress
        previous = now
        springEnd = .infinity
        if let timing = curve, case .spring = timing.kind {
            previous += timing.delay
            springEnd = previous + timing.duration
            curve?.delay = 0
        }
        motion.retarget(old: targets, new: items, curve: curve)
        targets = items
    }

    func draw(_ e: Element, _ fields: LoomRecord, _ painter: Painter, _ c: Canvas, _ bounds: CGRect, _ radii: Radii) -> Bool {
        update(e, fields, painter)
        guard !targets.isEmpty, let name = fields["value"]?.asString else { return false }
        let wanted = fields["passes"] ?? .null, passes = painter.passes(wanted)
        guard wanted == .null || wanted.asList?.count == passes.count, passes.isEmpty || own && !painter.losesBlend(e, c) else { return false }
        let arguments = ShaderArguments(fields["args"]?.asList ?? [], painter.palette, limit: painter.trusted ? 1e6 : Double(LoomShaderCode.maxUntrustedArgument))
        if own || name != "quad" && glyphs?.outline != false {
            let running = own && !painter.reducesMotion && fields["animated"]?.isTruthy == true
            let ticking = clock.sample(fields["clock"] ?? .null, running: running, in: painter)
            let seconds = Float(clock.seconds.truncatingRemainder(dividingBy: 3600))
            let host = asset.flatMap { painter.images.host?($0.name, bounds.size) }
            if let asset {
                if let host { painter.recordPicture(host.id, hosted: (asset.name, bounds.size)) }
                else { painter.spoil() }
            }
            if let next = host?.next { painter.pace(next) }
            let atlas = glyphs.flatMap { painter.portableFills.atlases.atlas($0, scale: CGFloat(c.scale), in: painter) }
            let image = host?.id ?? asset.flatMap { painter.images.picture($0.name) }
            let drawn = painter.portableFills.records(name, targets: targets, positions: motion.shown, asset: asset, image: image.map(InstanceImage.init), atlas: atlas, passes: passes,
                                                      for: e, size: bounds.size, magnitude: Double(c.t.magnitude * c.scale), arguments: arguments,
                                                      time: seconds, moving: ticking || motion.isMoving || host?.next != nil, turn: turn)
            if let picture = drawn.picture { c.pixels(picture.bgra, width: picture.width, bounds, picture: bounds, radii) }
            else { painter.spoil() }
            return drawn.waits || ticking || motion.isMoving && !painter.animations.stands(e)
        }
        let ink = arguments.ink(0) ?? Ink(1, 1, 1)
        let face = glyphs.map { painter.palette.face($0.font) }
        var lines: [String: TextBlock] = [:]
        c.clipping(bounds, radii) { clipped in
            for (i, instance) in targets.enumerated() {
                let v = motion.shown[i]
                let scale = Double(v[4]), opacity = Double(max(0, min(1, v[6])))
                guard opacity > 0, scale != 0, v.prefix(7).allSatisfy({ abs($0) <= LoomShaderInstanceSpec.limit }) else { continue }
                let x = Double(bounds.minX) + Double(v[0]), y = Double(bounds.minY) + Double(v[1])
                var canvas = clipped.moved(x, y, opacity: opacity)
                if let glyphs, let face {
                    guard v[2] == 0, v[3] == 0, v[5] == 0, scale == 1 else { continue }
                    let name: String
                    if let glyph = instance.glyph {
                        guard names.contains(glyph) else { continue }
                        name = glyph
                    } else {
                        guard glyphs.glyphs.indices.contains(instance.cell) else { continue }
                        name = glyphs.glyphs[instance.cell]
                    }
                    let line = lines[name] ?? painter.type.line(name, face, ink)
                    lines[name] = line
                    guard let baseline = line.baselines.first, let width = line.widths.first else { continue }
                    canvas.text(line, x: 0, y: -baseline, width: width, align: .start, tint: ink)
                } else {
                    let width = abs(Double(v[2]) * scale), height = abs(Double(v[3]) * scale)
                    guard width > 0, height > 0, max(width, height) <= LoomRuntimeLimits.coordinate else { continue }
                    if v[5] != 0 { canvas.t = Affine.rotation(Double(v[5]) * .pi / 180).then(canvas.t) }
                    canvas.fill(CGRect(x: -width / 2, y: -height / 2, width: width, height: height), ink)
                }
            }
        }
        return motion.isMoving && !painter.animations.stands(e)
    }
}
