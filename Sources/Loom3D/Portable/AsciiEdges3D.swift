import Foundation
import LoomSIMD

struct AsciiEdges3D {
    private struct Blur {
        var narrow = F4.zero
        var wide = F4.zero
    }

    private struct Signs {
        var depth = F4.zero
        var facing = F4.zero
        var detail = F4.zero

        @inline(__always) static func weighted(_ a: Signs, _ b: Signs, _ c: Signs) -> Signs {
            Signs(depth: a.depth + 2 * b.depth + c.depth, facing: a.facing + 2 * b.facing + c.facing, detail: a.detail + 2 * b.detail + c.detail)
        }

        @inline(__always) static func - (a: Signs, b: Signs) -> Signs {
            Signs(depth: a.depth - b.depth, facing: a.facing - b.facing, detail: a.detail - b.detail)
        }

        @inline(__always) func before(_ next: Signs) -> Signs {
            Signs(depth: AsciiEdges3D.before(depth, next.depth), facing: AsciiEdges3D.before(facing, next.facing), detail: AsciiEdges3D.before(detail, next.detail))
        }

        @inline(__always) func after(_ next: Signs) -> Signs {
            Signs(depth: AsciiEdges3D.after(depth, next.depth), facing: AsciiEdges3D.after(facing, next.facing), detail: AsciiEdges3D.after(detail, next.detail))
        }

        @inline(__always) mutating func extend(from lane: Int) {
            for i in lane + 1..<4 { (depth[i], facing[i], detail[i]) = (depth[lane], facing[lane], detail[lane]) }
        }
    }

    private let frame: AsciiInput3D
    private let width: Int
    private let height: Int
    private let packs: Int
    private let lastLane: Int
    private var light: [F4]
    private var blurs: [Blur]
    private var signs: [Signs]
    private var across: [Signs]

    init(_ frame: AsciiInput3D) {
        (self.frame, width, height) = (frame, frame.width, frame.height)
        (packs, lastLane) = ((frame.width + 3) / 4, (frame.width - 1) & 3)
        light = Array(repeating: .zero, count: packs + 2)
        blurs = Array(repeating: Blur(), count: packs * 5)
        signs = Array(repeating: Signs(), count: (packs + 2) * 3)
        across = Array(repeating: Signs(), count: packs * 3)
    }

    @inline(__always) private static func before(_ a: F4, _ b: F4) -> F4 { F4(a.w, b.x, b.y, b.z) }
    @inline(__always) private static func after(_ a: F4, _ b: F4) -> F4 { F4(a.y, a.z, a.w, b.x) }

    private mutating func blur(_ row: Int) {
        let pixels = frame.pixels, start = row * width, out = row % 5 * packs
        for pack in 0..<packs {
            let p = (start + pack * 4) * 4, last = (start + width - 1) * 4
            let a = p, b = min(p + 4, last), c = min(p + 8, last), d = min(p + 12, last)
            let red = F4(Float(pixels[a]), Float(pixels[b]), Float(pixels[c]), Float(pixels[d])) / 255
            let green = F4(Float(pixels[a + 1]), Float(pixels[b + 1]), Float(pixels[c + 1]), Float(pixels[d + 1])) / 255
            let blue = F4(Float(pixels[a + 2]), Float(pixels[b + 2]), Float(pixels[c + 2]), Float(pixels[d + 2])) / 255
            light[pack + 1] = red * 0.2126 + green * 0.7152 + blue * 0.0722
        }
        light[0] = F4(repeating: light[1].x)
        light[packs + 1] = F4(repeating: light[packs].w)
        var last = light[0], middle = light[1]
        for pack in 0..<packs {
            let next = light[pack + 2]
            let a = F4(last.z, last.w, middle.x, middle.y), b = Self.before(last, middle)
            let d = Self.after(middle, next), e = F4(middle.z, middle.w, next.x, next.y)
            let narrow: F4 = b + 2 * middle + d
            let wide: F4 = a + 4 * b + 6 * middle + 4 * d + e
            blurs[out + pack] = Blur(narrow: narrow / 4, wide: wide / 16)
            (last, middle) = (middle, next)
        }
    }

    private mutating func load(_ row: Int) {
        let source = row * width, slot = row % 3, out = slot * (packs + 2), packs = packs, height = height
        func line(_ y: Int) -> Int { min(height - 1, max(0, y)) % 5 * packs }
        let a = line(row - 2), b = line(row - 1), c = line(row), d = line(row + 1), e = line(row + 2)
        for pack in 0..<packs {
            let above = blurs[b + pack], middle = blurs[c + pack], below = blurs[d + pack]
            let fine: F4 = (above.narrow + 2 * middle.narrow + below.narrow) / 4
            let side: F4 = blurs[a + pack].wide + 4 * above.wide + 4 * below.wide + blurs[e + pack].wide
            let soft: F4 = (side + 6 * middle.wide) / 16
            let p = source + pack * 4, last = source + width - 1, q = min(p + 1, last), r = min(p + 2, last), s = min(p + 3, last)
            let facing = F4(Float(frame.info[p].w), Float(frame.info[q].w), Float(frame.info[r].w), Float(frame.info[s].w)) / 255
            signs[out + pack + 1] = Signs(depth: F4(frame.depth[p], frame.depth[q], frame.depth[r], frame.depth[s]), facing: facing,
                                          detail: F4.zero.replacing(with: 1, where: fine - soft .> 0.004))
        }
        signs[out + packs].extend(from: lastLane)
        var first = signs[out + 1], end = signs[out + packs]
        first = Signs(depth: F4(repeating: first.depth.x), facing: F4(repeating: first.facing.x), detail: F4(repeating: first.detail.x))
        end = Signs(depth: F4(repeating: end.depth.w), facing: F4(repeating: end.facing.w), detail: F4(repeating: end.detail.w))
        (signs[out], signs[out + packs + 1]) = (first, end)
        var last = first, middle = signs[out + 1]
        for pack in 0..<packs {
            let next = signs[out + pack + 2]
            across[slot * packs + pack] = .weighted(last.before(middle), middle, middle.after(next))
            (last, middle) = (middle, next)
        }
    }

    private static func direction(_ x: Float, _ y: Float) -> UInt8 {
        let angle = atan2(y, x)
        return UInt8((angle < 0 ? angle + 3.1415927 : angle) / 0.7853982 + 0.5) & 3
    }

    private func trace(_ row: Int, _ edges: inout [UInt8]) {
        let above = max(row - 1, 0) % 3, below = min(row + 1, height - 1) % 3, stride = packs + 2
        let top = above * stride, middle = row % 3 * stride, bottom = below * stride
        var last = Signs.weighted(signs[top], signs[middle], signs[bottom])
        var high = signs[top + 1], centre = signs[middle + 1], low = signs[bottom + 1], before = signs[middle]
        var column = Signs.weighted(high, centre, low)
        for pack in 0..<packs {
            let nextHigh = signs[top + pack + 2], next = signs[middle + pack + 2], nextLow = signs[bottom + pack + 2]
            let nextColumn = Signs.weighted(nextHigh, next, nextLow)
            let x = column.after(nextColumn) - last.before(column), y = across[below * packs + pack] - across[above * packs + pack]
            let depth = centre.depth, left = Self.before(before.depth, depth), right = Self.after(depth, next.depth)
            let bend: F4 = 4 * depth - high.depth - low.depth - left - right
            let farthest: F4 = simd_max(simd_max(high.depth, low.depth), simd_max(left, right))
            let gap: F4 = 1 - simd_max(depth, farthest)
            let near: F4 = 0.6 * simd_max(F4(repeating: 1e-6), gap)
            let depthStrength: F4 = x.depth * x.depth + y.depth * y.depth
            let facingStrength: F4 = x.facing * x.facing + y.facing * y.facing
            let detailStrength: F4 = x.detail * x.detail + y.detail * y.detail
            let outlined = (simd_abs(bend) .> near) .& (depthStrength .> 0)
            let creased = (facingStrength .> 0.55 * 0.55) .& (depth .< 1)
            let detailed = detailStrength .> 2.25
            (last, column, high, before, centre, low) = (column, nextColumn, nextHigh, centre, next, nextLow)
            guard any(outlined .| creased .| detailed) else { continue }
            let start = row * width + pack * 4
            for lane in 0..<(pack < packs - 1 ? 4 : lastLane + 1) {
                if outlined[lane] {
                    edges[start + lane] = 5 + Self.direction(x.depth[lane], y.depth[lane])
                } else if creased[lane] {
                    edges[start + lane] = 1 + Self.direction(x.facing[lane], y.facing[lane])
                } else if detailed[lane] {
                    let style = frame.info[start + lane].y
                    if style != AsciiNodeStyle.water.rawValue, style != AsciiNodeStyle.grass.rawValue { edges[start + lane] = 1 + Self.direction(x.detail[lane], y.detail[lane]) }
                }
            }
        }
    }

    mutating func find(into edges: inout [UInt8]) {
        if edges.count == frame.info.count {
            for i in edges.indices { edges[i] = 0 }
        } else {
            edges = Array(repeating: 0, count: frame.info.count)
        }
        for row in 0..<min(2, height) { blur(row) }
        for row in 0..<height {
            if row + 2 < height { blur(row + 2) }
            load(row)
            if row > 0 { trace(row - 1, &edges) }
        }
        trace(height - 1, &edges)
    }
}
