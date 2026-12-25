import Foundation

struct GLTFTextureCoordinates: Equatable {
    static let plain = Self(attribute: "TEXCOORD_0", offset: .zero, uAxis: SIMD2(1, 0), vAxis: SIMD2(0, 1))

    let attribute: String
    private let offset: SIMD2<Double>
    private let uAxis: SIMD2<Double>
    private let vAxis: SIMD2<Double>

    private init(attribute: String, offset: SIMD2<Double>, uAxis: SIMD2<Double>, vAxis: SIMD2<Double>) {
        (self.attribute, self.offset, self.uAxis, self.vAxis) = (attribute, offset, uAxis, vAxis)
    }

    init?(info: JObject, material: Int, texture: String = "baseColorTexture") throws {
        let what = "material \(material) \(texture)"
        guard let extensions = J.object(info["extensions"] ?? .object([:])) else { throw GLTFError.malformed("\(what) extensions is invalid") }
        let raw = extensions["KHR_texture_transform"]
        guard raw != nil || info["texCoord"] != nil else { return nil }
        let context = "\(what) KHR_texture_transform"
        guard let ext = J.object(raw ?? .object([:])) else { throw GLTFError.malformed("\(context) is invalid") }
        let fallback = try J.optionalIndex(info, "texCoord", below: Int.max, what: what) ?? 0
        let set = try J.optionalIndex(ext, "texCoord", below: Int.max, what: context) ?? fallback
        attribute = "TEXCOORD_\(set)"

        func pair(_ key: String, default value: Double) throws -> SIMD2<Double> {
            guard let raw = ext[key] else { return SIMD2(repeating: value) }
            guard let v = J.floats(raw, count: 2) else { throw GLTFError.malformed("\(context) \(key) is invalid") }
            return SIMD2(Double(v[0]), Double(v[1]))
        }
        offset = try pair("offset", default: 0)
        let scale = try pair("scale", default: 1)
        guard let angle = J.number(ext["rotation"] ?? .number(0)) else { throw GLTFError.malformed("\(context) rotation is invalid") }
        let c = cos(angle), s = sin(angle)
        uAxis = SIMD2(c, s) * scale.x
        vAxis = SIMD2(-s, c) * scale.y
    }

    static func read(_ mapping: Self?, attributes: JObject, store: GLTFStore, vertexCount: Int, what: String) throws -> [Float] {
        let name = mapping?.attribute ?? "TEXCOORD_0"
        guard let index = try J.optionalIndex(attributes, name, below: store.accessors.count, what: what) else {
            if mapping != nil { throw GLTFError.malformed("\(what) is missing \(name)") }
            return []
        }
        let accessor = store.accessors[index]
        guard accessor.count == vertexCount else { throw GLTFError.malformed("\(what) \(name) count differs from POSITION") }
        guard accessor.component != .uint, accessor.component != .float || !accessor.normalized else {
            throw GLTFError.malformed("\(what) \(name) component type is invalid")
        }
        var uv = try store.floats(index, [.vec2], what: "\(what) \(name)")
        guard let mapping else {
            for i in stride(from: 1, to: uv.count, by: 2) { uv[i] = 1 - uv[i] }
            return uv
        }
        for i in stride(from: 0, to: uv.count, by: 2) {
            let point = mapping.uAxis * Double(uv[i]) + mapping.vAxis * Double(uv[i + 1]) + mapping.offset
            uv[i] = Float(point.x)
            uv[i + 1] = Float(1 - point.y)
            guard uv[i].isFinite, uv[i + 1].isFinite else { throw GLTFError.malformed("\(what) transformed \(name) is not finite") }
        }
        return uv
    }
}
