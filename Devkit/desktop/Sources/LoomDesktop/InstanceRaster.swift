import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomUI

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

    @inline(__always)
    private func texel(_ i: Int) -> SIMD4<Float> {
        SIMD4(Float(bgra[i + 2]), Float(bgra[i + 1]), Float(bgra[i]), Float(bgra[i + 3])) / 255
    }

    func sample(_ uv: SIMD2<Float>) -> SIMD4<Float> {
        guard uv.x.isFinite, uv.y.isFinite else { return .zero }
        let x = min(1, max(0, uv.x)) * Float(width), y = min(1, max(0, uv.y)) * Float(height)
        if !linear { return texel((min(height - 1, Int(y)) * width + min(width - 1, Int(x))) * 4) }
        let i = x < 0.5 ? -1 : Int(x - 0.5), j = y < 0.5 ? -1 : Int(y - 0.5)
        let fx = x - 0.5 - Float(i), fy = y - 0.5 - Float(j)
        let left = max(0, i) * 4, right = min(width - 1, i + 1) * 4, top = max(0, j) * width * 4, bottom = min(height - 1, j + 1) * width * 4
        let a = texel(top + left) * (1 - fx) + texel(top + right) * fx
        let b = texel(bottom + left) * (1 - fx) + texel(bottom + right) * fx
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
    var cellBox = SIMD4<Float>.zero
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
    init?(_ packed: [Float], at index: Int) {
        let start = index * LoomShaderInstanceSpec.floatsPerInstance
        let v = Array(packed[start ..< start + LoomShaderInstanceSpec.floatsPerInstance])
        guard v.allSatisfy(\.isFinite) else { return nil }
        self.init(center: SIMD2(v[0], v[1]), size: SIMD2(v[2], v[3]) * v[4], angle: v[5], opacity: v[6], index: index, cell: v[7],
                  cellRect: SIMD4(v[8], v[9], v[10], v[11]), cellBox: SIMD4(v[16], v[17], v[18], v[19]), args: SIMD4(v[12], v[13], v[14], v[15]))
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
            fragment.set(.instanceCellBox, quad.cellBox)
        }
        var color: [SIMD4<Float>] = []
        swap(&color, &self.color)
        defer { swap(&color, &self.color) }
        let texture = texture, tint = tint, scale = scale
        for y in area.y {
            let py = (Float(y) + 0.5) / scale.y, dy = py - center.y, row = y * width
            for x in stride(from: area.x.lowerBound, to: area.x.upperBound, by: 4) {
                let columns = SIMD4<Int32>(0, 1, 2, 3) &+ Int32(x), px = (SIMD4<Float>(columns) + 0.5) / scale.x, dx = px - center.x
                let u = (dx * c + dy * s) / size.x + 0.5, v = (dy * c - dx * s) / size.y + 0.5
                let inside = (u .>= 0) .& (u .< 1) .& (v .>= 0) .& (v .< 1) .& (columns .< Int32(area.x.upperBound))
                guard any(inside) else { continue }
                let cellU = rect.x + u * rect.z, cellV = rect.y + v * rect.w
                if let fragment {
                    fragment.set(.position, lanes: px, SIMD4(repeating: py))
                    fragment.set(.instanceUV, lanes: u, v)
                    fragment.set(.instanceCellUV, lanes: cellU, cellV)
                    let made = fragment.run(inside)
                    for i in 0 ..< 4 where inside[i] { Self.blend(SIMD4(made.x[i], made.y[i], made.z[i], made.w[i]), over: &color[row + x + i]) }
                } else if let texture {
                    for i in 0 ..< 4 where inside[i] {
                        let texel = texture.sample(SIMD2(cellU[i], cellV[i]))
                        Self.blend((tint.w > 0 ? tint * texel.w : texel) * opacity, over: &color[row + x + i])
                    }
                }
            }
        }
    }

    @inline(__always)
    private static func blend(_ v: SIMD4<Float>, over color: inout SIMD4<Float>) {
        guard v.x.isFinite, v.y.isFinite, v.z.isFinite, v.w.isFinite else { return }
        let source = unit(v)
        color = unit(source + color * (1 - source.w))
    }

    @inline(__always)
    private static func unit(_ v: SIMD4<Float>) -> SIMD4<Float> {
        let positive = SIMD4<Float>.zero.replacing(with: v, where: v .> 0)
        return SIMD4<Float>.one.replacing(with: positive, where: positive .< 1)
    }

    static func bgra(_ color: [SIMD4<Float>], covers: Bool = true) -> [UInt8] {
        func byte(_ v: Float) -> UInt8 { UInt8(min(max(v, 0), 1) * 255 + 0.5) }
        var result = [UInt8](repeating: 0, count: color.count * 4)
        for (at, v) in color.enumerated() where v != .zero {
            let a = min(v.w, 1), most = covers ? a : 1
            result[at * 4] = byte(min(v.z, most))
            result[at * 4 + 1] = byte(min(v.y, most))
            result[at * 4 + 2] = byte(min(v.x, most))
            result[at * 4 + 3] = byte(a)
        }
        return result
    }
}
