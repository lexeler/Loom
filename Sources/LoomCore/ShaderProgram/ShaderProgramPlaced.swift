import Foundation

public enum LoomPlacedSprites {
    public static func draw(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                            time: Float, arguments: [SIMD4<Float>], into color: inout [SIMD4<Float>]) {
        guard size.x > 0, size.y > 0, width > 0, height > 0, color.count == width * height else { return }
        let scale = SIMD2(Float(width) / size.x, Float(height) / size.y)
        for machine in [fragment, placer] {
            machine.set(.size, SIMD4(size.x, size.y, 0, 0))
            machine.set(.targetSize, SIMD4(size.x, size.y, 0, 0))
            machine.set(.scale, SIMD4(scale.x, 0, 0, 0))
            machine.set(.time, SIMD4(time, 0, 0, 0))
            for (i, v) in arguments.prefix(8).enumerated() { machine.setArgument(i, v) }
        }
        placer.set(.instanceOpacity, SIMD4(1, 0, 0, 0))
        placer.set(.instanceCellRect, SIMD4(0, 0, 1, 1))
        fragment.set(.instanceCellRect, SIMD4(0, 0, 1, 1))
        for index in 0 ..< count {
            placer.set(.instanceIndex, SIMD4(Float(index), 0, 0, 0))
            let p = placer.place()
            guard p.count == 16, p.allSatisfy(\.isFinite), p[12] > 0, p[2] > 0 else { continue }
            let center = SIMD2(p[0], p[1]), side = p[2], turn = SIMD2(cos(p[3]), sin(p[3]))
            let reach = side * 0.5 * (abs(turn.x) + abs(turn.y))
            let x0 = max(0, Int(((center.x - reach) * scale.x).rounded(.down))), x1 = min(width, Int(((center.x + reach) * scale.x).rounded(.up)))
            let y0 = max(0, Int(((center.y - reach) * scale.y).rounded(.down))), y1 = min(height, Int(((center.y + reach) * scale.y).rounded(.up)))
            guard x0 < x1, y0 < y1 else { continue }
            fragment.set(.instanceOpacity, SIMD4(min(p[12], 1), 0, 0, 0))
            fragment.set(.instanceCell, SIMD4(p[13], 0, 0, 0))
            fragment.set(.instanceIndex, SIMD4(Float(index), 0, 0, 0))
            fragment.set(.instanceArgs, SIMD4(p[4], p[5], p[6], p[7]))
            fragment.set(.instanceCellBox, SIMD4(p[8], p[9], p[10], p[11]))
            for y in y0 ..< y1 {
                let dy = (Float(y) + 0.5) / scale.y - center.y, row = y * width
                for x in stride(from: x0, to: x1, by: 4) {
                    let columns = SIMD4<Int32>(0, 1, 2, 3) &+ Int32(x), px = (SIMD4<Float>(columns) + 0.5) / scale.x, dx = px - center.x
                    let u = (dx * turn.x + dy * turn.y) / side + 0.5, v = (dy * turn.x - dx * turn.y) / side + 0.5
                    let inside = (u .>= 0) .& (u .<= 1) .& (v .>= 0) .& (v .<= 1) .& (columns .< Int32(x1))
                    guard any(inside) else { continue }
                    fragment.set(.position, lanes: px, SIMD4(repeating: (Float(y) + 0.5) / scale.y))
                    fragment.set(.instanceUV, lanes: u, v)
                    fragment.set(.instanceCellUV, lanes: u, v)
                    let made = fragment.run(inside)
                    for i in 0 ..< 4 where inside[i] {
                        let v = SIMD4(made.x[i], made.y[i], made.z[i], made.w[i])
                        guard v.x.isFinite, v.y.isFinite, v.z.isFinite, v.w.isFinite else { continue }
                        let src = SIMD4(max(v.x, 0), max(v.y, 0), max(v.z, 0), min(max(v.w, 0), 1)), at = row + x + i
                        color[at] = src + color[at] * (1 - src.w)
                    }
                }
            }
        }
    }
}
