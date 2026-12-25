import Foundation

private protocol PlacedSpriteTarget {
    mutating func blend(_ source: SIMD4<Float>, at index: Int, x: Int, y: Int)
}

extension Array: PlacedSpriteTarget where Element == SIMD4<Float> {
    @inline(__always) fileprivate mutating func blend(_ source: SIMD4<Float>, at index: Int, x: Int, y: Int) {
        self[index] = source + self[index] * (1 - source.w)
    }
}

public final class LoomPlacedSpriteLayer {
    private static let side = 32
    private static let maxSide = 16_384

    private final class Tile {
        let width: Int
        let height: Int
        var colors: [SIMD4<Float>]

        init(width: Int, height: Int) {
            self.width = width
            self.height = height
            colors = Array(repeating: .zero, count: width * height)
        }
    }

    fileprivate let width: Int
    fileprivate let height: Int
    private let columns: Int
    private let tileCount: Int
    private var tiles: [Tile?] = []
    private var touched: [Int] = []
    private var lastIndex = -1
    private var lastTile: Tile?
    private(set) var allocatedPixels = 0

    public init?(width: Int, height: Int) {
        guard (1...Self.maxSide).contains(width), (1...Self.maxSide).contains(height) else { return nil }
        self.width = width
        self.height = height
        columns = (width - 1) / Self.side + 1
        tileCount = columns * ((height - 1) / Self.side + 1)
    }

    public func forEachPixel(_ body: (Int, SIMD4<Float>) -> Void) {
        for index in touched {
            guard let tile = tiles[index] else { continue }
            let left = index % columns * Self.side, top = index / columns * Self.side
            let values = tile.colors
            for y in 0 ..< tile.height {
                let row = (top + y) * width + left, start = y * tile.width
                for x in 0 ..< tile.width {
                    let v = values[start + x]
                    if v.w > 0 || v.x > 0 || v.y > 0 || v.z > 0 { body(row + x, v) }
                }
            }
        }
    }
}

extension LoomPlacedSpriteLayer: PlacedSpriteTarget {
    @inline(__always) fileprivate func blend(_ source: SIMD4<Float>, at index: Int, x: Int, y: Int) {
        if tiles.isEmpty {
            guard source != .zero else { return }
            tiles = Array(repeating: nil, count: tileCount)
        }
        let column = x / Self.side, row = y / Self.side, key = row * columns + column
        if key != lastIndex {
            lastIndex = key
            lastTile = tiles[key]
        }
        if lastTile == nil {
            guard source != .zero else { return }
            let tile = Tile(width: min(Self.side, width - column * Self.side), height: min(Self.side, height - row * Self.side))
            tiles[key] = tile
            lastTile = tile
            touched.append(key)
            allocatedPixels += tile.width * tile.height
        }
        guard let tile = lastTile else { return }
        let at = (y % Self.side) * tile.width + x % Self.side
        tile.colors[at] = source + tile.colors[at] * (1 - source.w)
    }
}

package struct LoomPlacedSpriteCoverage {
    private var remainingPixels: Int
    private var remainingInstances = 512
    private let width: Int
    private let height: Int
    private let size: SIMD2<Float>
    private let scale: SIMD2<Float>

    package init?(width: Int, height: Int, size: SIMD2<Float>) {
        guard (1...16_384).contains(width), (1...16_384).contains(height), size.x > 0, size.y > 0,
              size.x.isFinite, size.y.isFinite else { return nil }
        self.width = width
        self.height = height
        self.size = size
        scale = SIMD2(Float(width) / size.x, Float(height) / size.y)
        guard scale.x.isFinite, scale.y.isFinite else { return nil }
        remainingPixels = max(1, width * height / 8)
    }

    package mutating func add(placer: LoomShaderMachine, count: Int, time: Float, arguments: [SIMD4<Float>]) -> Bool {
        guard count >= 0, count <= remainingInstances, placer.kind == .place, arguments.count == 8 else { return false }
        remainingInstances -= count
        let saved = placer.lanes
        defer { placer.lanes = saved }
        placer.set(.size, SIMD4(size.x, size.y, 0, 0))
        placer.set(.targetSize, SIMD4(size.x, size.y, 0, 0))
        placer.set(.scale, SIMD4(scale.x, 0, 0, 0))
        placer.set(.time, SIMD4(time, 0, 0, 0))
        for (i, v) in arguments.enumerated() { placer.setArgument(i, v) }
        placer.set(.instanceOpacity, SIMD4(1, 0, 0, 0))
        placer.set(.instanceCellRect, SIMD4(0, 0, 1, 1))
        for index in 0 ..< count {
            placer.set(.instanceIndex, SIMD4(Float(index), 0, 0, 0))
            let p = placer.place()
            guard p.count == 16, p.allSatisfy(\.isFinite), p[12] > 0, p[2] > 0 else { continue }
            let turn = SIMD2(cos(p[3]), sin(p[3])), reach = p[2] * 0.5 * (abs(turn.x) + abs(turn.y))
            let x0 = ((p[0] - reach) * scale.x).rounded(.down), x1 = ((p[0] + reach) * scale.x).rounded(.up)
            let y0 = ((p[1] - reach) * scale.y).rounded(.down), y1 = ((p[1] + reach) * scale.y).rounded(.up)
            guard x0.isFinite, x1.isFinite, y0.isFinite, y1.isFinite else { return false }
            let dx = max(0, Int(min(Float(width), max(0, x1))) - Int(min(Float(width), max(0, x0))))
            let dy = max(0, Int(min(Float(height), max(0, y1))) - Int(min(Float(height), max(0, y0))))
            let area = dx * dy
            guard area <= remainingPixels else { return false }
            remainingPixels -= area
        }
        return true
    }
}

public enum LoomPlacedSprites {
    public static func draw(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                            time: Float, arguments: [SIMD4<Float>], into color: inout [SIMD4<Float>]) {
        guard size.x > 0, size.y > 0, width > 0, height > 0, color.count == width * height else { return }
        drawPlaced(fragment: fragment, placer: placer, count: count, size: size, width: width, height: height, time: time, arguments: arguments, into: &color)
    }

    public static func draw(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                            time: Float, arguments: [SIMD4<Float>], into layer: LoomPlacedSpriteLayer) {
        guard size.x > 0, size.y > 0, width == layer.width, height == layer.height else { return }
        var target = layer
        drawPlaced(fragment: fragment, placer: placer, count: count, size: size, width: width, height: height, time: time, arguments: arguments, into: &target)
    }

    @inline(__always) private static func drawPlaced<T: PlacedSpriteTarget>(fragment: LoomShaderMachine, placer: LoomShaderMachine, count: Int, size: SIMD2<Float>, width: Int, height: Int,
                                                           time: Float, arguments: [SIMD4<Float>], into color: inout T) {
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
                        color.blend(src, at: at, x: x + i, y: y)
                    }
                }
            }
        }
    }
}
