import Foundation
import LoomCore

struct InstancePixels {
    let width: Int
    let height: Int
    let bgra: [UInt8]
}

struct InstanceTexture {
    let grid: LoomShaderInstanceGrid
    let width: Int
    let height: Int
    let bgra: [UInt8]
    let linear: Bool

    static func accepts(width: Int, height: Int) -> Bool {
        (1...2048).contains(width) && (1...2048).contains(height) && width * height <= 1_048_576
    }

    init?(width: Int, height: Int, bgra: [UInt8], columns: Int = 1, rows: Int = 1, linear: Bool = true) {
        guard Self.accepts(width: width, height: height), bgra.count == width * height * 4,
              let grid = LoomShaderInstanceGrid(columns: columns, rows: rows) else { return nil }
        self.grid = grid
        self.width = width
        self.height = height
        self.bgra = bgra
        self.linear = linear
    }

    init?(_ pixels: InstancePixels, columns: Int, rows: Int, linear: Bool) {
        self.init(width: pixels.width, height: pixels.height, bgra: pixels.bgra, columns: columns, rows: rows, linear: linear)
    }

    private func texel(_ x: Int, _ y: Int) -> SIMD4<Float> {
        let i = (min(height - 1, max(0, y)) * width + min(width - 1, max(0, x))) * 4
        return SIMD4(Float(bgra[i + 2]), Float(bgra[i + 1]), Float(bgra[i]), Float(bgra[i + 3])) / 255
    }

    func sample(_ uv: SIMD2<Float>) -> SIMD4<Float> {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        let x = min(1, max(0, uv.x)) * Float(width), y = min(1, max(0, uv.y)) * Float(height)
        if !linear { return texel(Int(x), Int(y)) }
        let i = Int((x - 0.5).rounded(.down)), j = Int((y - 0.5).rounded(.down))
        let fx = x - 0.5 - Float(i), fy = y - 0.5 - Float(j)
        let a = texel(i, j) * (1 - fx) + texel(i + 1, j) * fx
        let b = texel(i, j + 1) * (1 - fx) + texel(i + 1, j + 1) * fx
        return a * (1 - fy) + b * fy
    }
}

struct InstanceQuad {
    let center: SIMD2<Float>
    let size: SIMD2<Float>
    let angle: Float
    let opacity: Float
    let index: Int
    let cell: Float
    var cellRect = SIMD4<Float>(0, 0, 1, 1)
    let args: SIMD4<Float>

    func box(width: Int, height: Int, scale: SIMD2<Float>) -> (x: Range<Int>, y: Range<Int>)? {
        guard size.x != 0, size.y != 0, size.x.isFinite, size.y.isFinite, angle.isFinite else { return nil }
        let c = cos(angle), s = sin(angle)
        let dx = 0.5 * (abs(size.x * c) + abs(size.y * s)), dy = 0.5 * (abs(size.x * s) + abs(size.y * c))
        func edge(_ x: Float, _ limit: Int, _ rule: FloatingPointRoundingRule) -> Int {
            Int(min(Float(limit), max(0, x.rounded(rule))))
        }
        let x0 = edge((center.x - dx) * scale.x, width, .down), x1 = edge((center.x + dx) * scale.x, width, .up)
        let y0 = edge((center.y - dy) * scale.y, height, .down), y1 = edge((center.y + dy) * scale.y, height, .up)
        return x0 < x1 && y0 < y1 ? (x0 ..< x1, y0 ..< y1) : nil
    }
}

extension InstanceQuad {
    init?(_ instance: LoomShaderInstanceSpec, values v: [Float], index: Int, grid: LoomShaderInstanceGrid?) {
        guard v.count == LoomShaderInstanceSpec.fieldCount, v.allSatisfy(\.isFinite) else { return nil }
        self.init(center: SIMD2(v[0], v[1]), size: SIMD2(v[2], v[3]) * v[4], angle: v[5] * .pi / 180, opacity: max(0, min(1, v[6])),
                  index: index, cell: Float(instance.cell), cellRect: (instance.glyph == nil ? grid?.rect(at: instance.cell) : nil) ?? SIMD4(0, 0, 1, 1),
                  args: SIMD4(v[7], v[8], v[9], v[10]))
    }
}

final class InstanceRaster {
    private let width: Int
    private let height: Int
    private let scale: SIMD2<Float>
    private let fragment: LoomShaderMachine?
    private let texture: InstanceTexture?
    private let tint: SIMD4<Float>
    private(set) var color: [SIMD4<Float>]

    init(width: Int, height: Int, size: CGSize, fragment: LoomShaderMachine?, texture: InstanceTexture?, arguments: [SIMD4<Float>], time: Float) {
        self.width = width
        self.height = height
        scale = SIMD2(Float(width) / Float(size.width), Float(height) / Float(size.height))
        self.fragment = fragment
        self.texture = texture
        let ink = arguments.first ?? .zero
        tint = SIMD4(ink.x * ink.w, ink.y * ink.w, ink.z * ink.w, ink.w)
        color = Array(repeating: .zero, count: width * height)
        if let fragment {
            configure(fragment, size: size, arguments: arguments, time: time)
            if let texture { fragment.sampler = { image, uv, _ in image == .input0 ? texture.sample(uv) : .zero } }
        }
    }

    deinit {
        if texture != nil { fragment?.sampler = { _, _, _ in .zero } }
    }

    private func configure(_ machine: LoomShaderMachine, size: CGSize, arguments: [SIMD4<Float>], time: Float) {
        machine.set(.size, SIMD4(Float(size.width), Float(size.height), 0, 0))
        machine.set(.targetSize, SIMD4(Float(width), Float(height), 0, 0))
        machine.set(.scale, SIMD4(scale.x, 0, 0, 0))
        machine.set(.time, SIMD4(time, 0, 0, 0))
        for (i, v) in arguments.enumerated() { machine.setArgument(i, v) }
    }

    static func pixels(_ quads: [InstanceQuad], width: Int, height: Int, size: CGSize) -> (boxes: Double, covered: Double) {
        let scale = SIMD2(Float(width) / Float(size.width), Float(height) / Float(size.height))
        return quads.reduce((0, 0)) { total, quad in
            guard let box = quad.box(width: width, height: height, scale: scale) else { return total }
            let pixels = Double(box.x.count * box.y.count), w = Double(abs(quad.size.x * scale.x)), h = Double(abs(quad.size.y * scale.y))
            return (total.boxes + pixels, total.covered + min(pixels, w * h + w + h + 1))
        }
    }

    func draw(_ quad: InstanceQuad) {
        guard let area = quad.box(width: width, height: height, scale: scale) else { return }
        let c = cos(quad.angle), s = sin(quad.angle), center = quad.center, size = quad.size, rect = quad.cellRect, opacity = quad.opacity
        if let fragment {
            fragment.set(.instanceOpacity, SIMD4(opacity, 0, 0, 0))
            fragment.set(.instanceCell, SIMD4(quad.cell, 0, 0, 0))
            fragment.set(.instanceIndex, SIMD4(Float(quad.index), 0, 0, 0))
            fragment.set(.instanceArgs, quad.args)
            fragment.set(.instanceCellRect, rect)
            fragment.set(.instanceCellBox, .zero)
        }
        for y in area.y {
            for x in area.x {
                let point = SIMD2((Float(x) + 0.5) / scale.x, (Float(y) + 0.5) / scale.y), d = point - center
                let uv = SIMD2(d.x * c + d.y * s, d.y * c - d.x * s) / size + 0.5
                guard uv.x >= 0, uv.x < 1, uv.y >= 0, uv.y < 1 else { continue }
                let cellUV = SIMD2(rect.x + uv.x * rect.z, rect.y + uv.y * rect.w)
                let v: SIMD4<Float>
                if let fragment {
                    fragment.set(.position, SIMD4(point.x, point.y, 0, 0))
                    fragment.set(.instanceUV, SIMD4(uv.x, uv.y, 0, 0))
                    fragment.set(.instanceCellUV, SIMD4(cellUV.x, cellUV.y, 0, 0))
                    v = fragment.run()
                } else if let texture {
                    let texel = texture.sample(cellUV)
                    v = (tint.w > 0 ? tint * texel.w : texel) * opacity
                } else { continue }
                guard v.x.isFinite, v.y.isFinite, v.z.isFinite, v.w.isFinite else { continue }
                let src = v.clamped(lowerBound: .zero, upperBound: .one), at = y * width + x
                color[at] = (src + color[at] * (1 - src.w)).clamped(lowerBound: .zero, upperBound: .one)
            }
        }
    }

    static func bgra(_ color: [SIMD4<Float>]) -> [UInt8] {
        func byte(_ v: Float) -> UInt8 { UInt8(min(max(v, 0), 1) * 255 + 0.5) }
        var result = [UInt8](repeating: 0, count: color.count * 4)
        for (at, v) in color.enumerated() {
            let a = min(v.w, 1)
            result[at * 4] = byte(min(v.z, a))
            result[at * 4 + 1] = byte(min(v.y, a))
            result[at * 4 + 2] = byte(min(v.x, a))
            result[at * 4 + 3] = byte(a)
        }
        return result
    }
}
