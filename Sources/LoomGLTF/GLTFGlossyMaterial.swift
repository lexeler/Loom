import Foundation
import LoomModelPayload

struct GLTFGlossyMaterial {
    struct Key: Hashable {
        let diffuseImage: Int
        let specularImage: Int
        let diffuse: GF3
        let specular: GF3
    }

    struct Picture {
        let texture: Int
        let image: Int
        let mapping: GLTFTextureCoordinates
        let info: JObject
    }

    static let plastic: Float = 0.04
    private static let linear = (0...255).map { level -> Float in
        let c = Float(level) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    private static let encoded = (0...65535).map { UInt8(GLTFMath.srgb(Float($0) / 65535) * 255 + 0.5) }

    let diffuse: GF3
    let specular: GF3

    func convert(_ diffuse: GF3, _ specular: GF3) -> (color: GF3, metalness: Float) {
        func brightness(_ c: GF3) -> Float { (0.299 * c.x * c.x + 0.587 * c.y * c.y + 0.114 * c.z * c.z).squareRoot() }
        let plastic = Self.plastic, share = (1 - specular.max()) / (1 - plastic), shine = brightness(specular)
        var metal: Float = 0
        if shine >= plastic {
            let b = brightness(diffuse) * share + shine - 2 * plastic, c = plastic - shine
            metal = min(1, max(0, (max(0, b * b - 4 * plastic * c).squareRoot() - b) / (2 * plastic)))
        }
        let painted = diffuse * (share / max(1 - metal, 1e-6)), plated = (specular - plastic * (1 - metal)) / max(metal, 1e-6)
        let color = painted + (plated - painted) * (metal * metal)
        return (color.clamped(lowerBound: GF3(repeating: 0), upperBound: GF3(repeating: 1)), metal)
    }

    func convert(_ paint: ModelPreviewPayload.Texture?, _ shine: ModelPreviewPayload.Texture?) -> (texture: ModelPreviewPayload.Texture, metalness: Float)? {
        guard paint != nil || shine != nil else { return nil }
        let width = max(paint?.width ?? 1, shine?.width ?? 1), height = max(paint?.height ?? 1, shine?.height ?? 1)
        func reader(_ picture: ModelPreviewPayload.Texture?, _ factor: GF3) -> (Int, Int) -> GF3 {
            guard let picture else { return { _, _ in factor } }
            let bytes = [UInt8](picture.pixels)
            return { x, y in
                let at = (y * picture.height / height * picture.width + x * picture.width / width) * 4
                return GF3(Self.linear[Int(bytes[at])], Self.linear[Int(bytes[at + 1])], Self.linear[Int(bytes[at + 2])]) * factor
            }
        }
        let first = reader(paint, diffuse), second = reader(shine, specular)
        var pixels = [UInt8](repeating: 255, count: width * height * 4), metal = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let made = convert(first(x, y), second(x, y)), at = (y * width + x) * 4
                metal += Double(made.metalness)
                for part in 0..<3 { pixels[at + part] = Self.encoded[Int(made.color[part] * 65535 + 0.5)] }
            }
        }
        return (ModelPreviewPayload.Texture(width: width, height: height, pixels: Data(pixels)), Float(metal / Double(width * height)))
    }
}

extension GF3 {
    fileprivate var srgb: GF3 { GF3(GLTFMath.srgb(x), GLTFMath.srgb(y), GLTFMath.srgb(z)) }
}

extension GLTFDocument {
    mutating func addGloss(_ m: JObject, index: Int, to material: inout ModelPreviewPayload.Material) {
        guard J.object(m["pbrMetallicRoughness"]) == nil, let json = J.object(J.object(m["extensions"])?["KHR_materials_pbrSpecularGlossiness"]) else { return }
        func limited(_ value: Float) -> Float { min(1, max(0, value)) }
        func color(_ v: [Float]) -> GF3 { GF3(limited(v[0]), limited(v[1]), limited(v[2])) }
        let factor = J.floats(json["diffuseFactor"], count: 4) ?? [1, 1, 1, 1]
        var look = GLTFGlossyMaterial(diffuse: color(factor), specular: color(J.floats(json["specularFactor"], count: 3) ?? [1, 1, 1]))
        let paint = picture(json["diffuseTexture"], material: index), gloss = limited(Float(J.number(json["glossinessFactor"]) ?? 1))
        var shine = picture(json["specularGlossinessTexture"], material: index), average: (color: GF3, alpha: Float)?
        if let picture = shine { average = smallColor(picture.image) }
        if json["specularGlossinessTexture"] != nil, average == nil { (look, shine) = (GLTFGlossyMaterial(diffuse: look.diffuse, specular: GF3(repeating: GLTFGlossyMaterial.plastic)), nil) }
        material.roughness = 1 - gloss * (average?.alpha ?? 1)
        material.metalness = 0
        material.color = GF4(look.diffuse.srgb, limited(factor[3]))
        func paintAsIs() {
            guard let paint, let texture = try? loadTexture(paint.texture, keepsAlpha: material.coverage != .opaque), texture >= 0 else { return }
            (material.texture, material.wrap) = (texture, wrap(paint.info))
            useCoordinates(paint.mapping, material: index)
        }
        guard material.coverage == .opaque else { return paintAsIs() }
        if let first = paint, let second = shine, first.mapping != second.mapping, let average {
            (look, shine) = (GLTFGlossyMaterial(diffuse: look.diffuse, specular: look.specular * average.color), nil)
        }
        guard let main = paint ?? shine else {
            let plain = look.convert(look.diffuse, look.specular)
            (material.color, material.metalness) = (GF4(plain.color.srgb, material.color.w), plain.metalness)
            return
        }
        let key = GLTFGlossyMaterial.Key(diffuseImage: paint?.image ?? -1, specularImage: shine?.image ?? -1, diffuse: look.diffuse, specular: look.specular)
        let made = glossyTextures[key] ?? convert(look, paint, shine)
        glossyTextures[key] = made
        guard made.texture >= 0 else { return paintAsIs() }
        (material.texture, material.metalness, material.wrap) = (made.texture, made.metalness, wrap(main.info))
        material.color = GF4(1, 1, 1, material.color.w)
        useCoordinates(main.mapping, material: index)
    }

    private mutating func convert(_ look: GLTFGlossyMaterial, _ paint: GLTFGlossyMaterial.Picture?, _ shine: GLTFGlossyMaterial.Picture?) -> (texture: Int32, metalness: Float) {
        let sizes = [paint, shine].compactMap { $0 }.map { glossySizes[$0.image] ?? 4 }
        guard textures.count < limits.maxTextures, !sizes.contains(0), textureBytes + (sizes.max() ?? 0) <= limits.maxTextureBytes else { return (-1, 0) }
        func load(_ picture: GLTFGlossyMaterial.Picture) -> ModelPreviewPayload.Texture? {
            let loaded = (try? imageData(picture.image)).flatMap { $0 }.flatMap {
                GLTFImages.rgba($0, maxDimension: limits.maxTextureDimension, maxSourcePixels: options.maxSourceImagePixels, keepsAlpha: false)
            }
            glossySizes[picture.image] = loaded?.pixels.count ?? 0
            return loaded
        }
        let first = paint.map { load($0) }, second = shine.map { load($0) }
        if case .some(.none) = first { return (-1, 0) }
        if case .some(.none) = second { return (-1, 0) }
        guard let made = look.convert(first ?? nil, second ?? nil), textureBytes + made.texture.pixels.count <= limits.maxTextureBytes else { return (-1, 0) }
        textures.append(made.texture)
        textureBytes += made.texture.pixels.count
        return (Int32(textures.count - 1), made.metalness)
    }

    private mutating func smallColor(_ ii: Int) -> (color: GF3, alpha: Float)? {
        if let known = glossyAverages[ii] { return known }
        var found: (color: GF3, alpha: Float)?
        if let data = (try? imageData(ii)).flatMap({ $0 }),
           let small = GLTFImages.rgba(data, maxDimension: 32, maxSourcePixels: options.maxSourceImagePixels, keepsAlpha: true) {
            var sum = SIMD4<Float>(repeating: 0)
            let bytes = [UInt8](small.pixels)
            for at in stride(from: 0, to: bytes.count - 3, by: 4) { sum += SIMD4(Float(bytes[at]), Float(bytes[at + 1]), Float(bytes[at + 2]), Float(bytes[at + 3])) }
            let alpha = max(sum.w, 1)
            found = (GF3(sum.x, sum.y, sum.z) / alpha, sum.w / (255 * Float(max(1, bytes.count / 4))))
        }
        glossyAverages[ii] = .some(found)
        return found
    }

    private mutating func picture(_ raw: Any?, material: Int) -> GLTFGlossyMaterial.Picture? {
        guard let info = J.object(raw), let ti = J.index(info["index"]), ti < texturesJSON.count, let ii = imageIndex(forTexture: ti),
              let mapping = try? GLTFTextureCoordinates(info: info, material: material) ?? .plain, provides(mapping.attribute, material: material) else { return nil }
        return .init(texture: ti, image: ii, mapping: mapping, info: info)
    }
}
