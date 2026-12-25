import Foundation
import LoomCore
import LoomSIMD
import LoomUI

struct GlossSlide3D: Equatable {
    var by = SIMD2<Float>(0, 0)
    var wait = 0.0
    var span = 1.0
    var every = 0.0
    var power: Float = 1
    var back = false
    var from = 0.0

    init?(_ value: Value?) {
        guard case let .record(r)? = value else { return nil }
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
            r[key]?.asDouble.map { $0.isFinite ? min(max($0, range.lowerBound), range.upperBound) : fallback } ?? fallback
        }
        by = GlossMap3D.pair(r["by"], by)
        wait = number("wait", 0, 0...3600)
        span = number("span", 1, 0.01...3600)
        every = number("every", 0, 0...7200)
        power = Float(number("power", 1, 0.1...10))
        back = r["back"]?.isTruthy ?? false
        from = number("from", 0, 0...1e12)
    }

    func offset(at time: Double) -> SIMD2<Float> {
        let travel = wait + span * (back ? 2 : 1)
        let moved = ((from + time).truncatingRemainder(dividingBy: max(every, travel)) - wait) / span
        let part = Float(min(max(back && moved > 1 ? 2 - moved : moved, 0), 1))
        return by * (power == 1 ? part : 1 - pow(1 - part, power))
    }
}

struct GlossMap3D: Equatable {
    static let ownPicture = F4(1, -1, 0, 1)

    private(set) var texture: Value = .null
    private(set) var picture: LoomShaderTextureSpec?
    var offset = SIMD2<Float>(0, 0)
    var scale = SIMD2<Float>(1, 1)
    var slide: GlossSlide3D?
    var isEmpty: Bool { texture == .null }

    init() {}

    init(_ value: Value?) {
        guard let value else { return }
        if let name = value.asString {
            show(name, wrap: nil, filter: nil)
            return
        }
        guard case let .record(r) = value, let name = r["asset"]?.asString else { return }
        show(name, wrap: r["wrap"], filter: r["filter"])
        offset = Self.pair(r["offset"], offset)
        scale = Self.pair(r["scale"], scale)
        slide = GlossSlide3D(r["slide"])
    }

    private mutating func show(_ name: String, wrap: Value?, filter: Value?) {
        guard !name.isEmpty else { return }
        texture = .record(LoomRecord(["asset": .string(String(name.prefix(200))), "wrap": wrap ?? .string("clamp"), "filter": filter ?? .string("trilinear")]))
        picture = LoomShaderTextureSpec(texture)
    }

    static func pair(_ v: Value?, _ fallback: SIMD2<Float>) -> SIMD2<Float> {
        if let l = v?.asList, l.count == 2 { return SIMD2(Scene3DModel.float(l[0], fallback.x), Scene3DModel.float(l[1], fallback.y)) }
        if let d = v?.asDouble, d.isFinite { return SIMD2(repeating: Scene3DModel.float(v, fallback.x)) }
        return fallback
    }

    func transform(at time: Double) -> F4 {
        let place = offset + (slide?.offset(at: time) ?? .zero)
        return F4(scale.x, scale.y, place.x, place.y)
    }
}

struct Gloss3D: Equatable {
    var texture = GlossMap3D()
    var emissive = GlossMap3D()
    var emission: Float = 0
    var metalness: Float = 0
    var roughness: Float = 0.5
    var clearcoat: Float = 0
    var coatRoughness: Float = 0
    var fill: Float = 0
    var lit = true
    private(set) var textures: Value?
    var slides: Bool { texture.slide != nil || emissive.slide != nil }

    func moves(from start: Double, to end: Double) -> Bool {
        slides && (texture.transform(at: start) != texture.transform(at: end) || emissive.transform(at: start) != emissive.transform(at: end))
    }

    init() {}

    init(_ r: LoomRecord) {
        texture = GlossMap3D(r["texture"])
        emissive = GlossMap3D(r["emissive"])
        emission = Scene3DModel.float(r["emission"], emissive.isEmpty ? 0 : 1).clamped(0...100)
        metalness = Scene3DModel.float(r["metalness"], 0).clamped(0...1)
        roughness = Scene3DModel.float(r["roughness"], 0.5).clamped(0...1)
        clearcoat = Scene3DModel.float(r["clearcoat"], 0).clamped(0...1)
        coatRoughness = Scene3DModel.float(r["coatRoughness"], 0).clamped(0...1)
        fill = Scene3DModel.float(r["fill"], 0).clamped(0...10)
        if !texture.isEmpty || !emissive.isEmpty { textures = .list([texture, emissive].filter { !$0.isEmpty }.map(\.texture)) }
    }

    static func plain(_ n: Node3D) -> Gloss3D {
        var gloss = Gloss3D()
        gloss.roughness = n.material == 2 ? Float(n.roughness) / 255 : 1
        gloss.metalness = n.material == 2 ? Float(n.metalness) / 255 : 0
        gloss.lit = n.material != 0
        return gloss
    }

    static func surface(_ n: Node3D, _ material: ModelMaterial3D) -> Gloss3D {
        var gloss = n.gloss ?? .plain(n)
        if n.gloss == nil, !n.hasMaterialOverride {
            gloss.lit = material.materialKind != 0
            gloss.metalness = Float(material.metalness) / 255
            gloss.roughness = Float(material.roughness) / 255
        }
        return gloss
    }
}

struct SceneLights3D {
    static let maxPoints = 4
    var ambient = F3.zero
    var direction = F3(0, -1, 0)
    var sun = F3.zero
    var points: [(place: F4, color: F3)] = []

    init(_ nodes: [Node3D]) {
        var lights = 0, hasSun = false
        for n in nodes where n.kind == .light && n.shown {
            let c = n.lightColor
            let light = F3(SceneLight3D.linear(c.x), SceneLight3D.linear(c.y), SceneLight3D.linear(c.z)) * n.intensity
            lights += 1
            switch n.lightKind {
            case .ambient: ambient += light
            case .directional where !hasSun:
                hasSun = true
                direction = n.direction
                sun = light
            case .point where points.count < Self.maxPoints: points.append((F4(n.worldPosition, n.range), light))
            default: break
            }
        }
        if lights == 0 {
            ambient = F3(repeating: 0.2)
            direction = simd_normalize(F3(-0.4, -1, -0.3))
            sun = F3(repeating: 0.8)
        }
    }
}
