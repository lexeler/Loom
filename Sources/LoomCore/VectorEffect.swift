import Foundation
import LoomGeometry

public struct VectorShadow: Hashable {
    public var dx: Float = 0
    public var dy: Float = 0
    public var blur: Float = 0
    public var color: UInt32 = 0x0000_00ff
    public var isInner = false
    public var isSolid = false
    public var isCutOut = false

    public init() {}
}

public struct VectorEffect: Hashable {
    public static let maxShadows = 8
    public static let maxBlur: Float = 1e4

    public var blur: Float = 0
    public var isLinear = false
    public var drawsSource = true
    public var shadows: [VectorShadow] = []

    public init() {}

    public var reach: Float {
        max(0, shadows.map { max(abs($0.dx), abs($0.dy)) + 3 * $0.blur }.max() ?? 0) + 3 * blur
    }

    func validate() -> Bool {
        guard blur.isFinite, blur >= 0, blur <= Self.maxBlur, shadows.count <= Self.maxShadows else { return false }
        return shadows.allSatisfy { $0.blur.isFinite && $0.blur >= 0 && $0.blur <= Self.maxBlur && abs($0.dx) < 1e6 && abs($0.dy) < 1e6 }
    }
}

extension VectorEffect {
    private static let mark: [Float] = [8_675_309, 4_242_421]

    static func pack(_ effects: [VectorEffect], _ nodes: [VectorNode]) -> [Float] {
        guard !effects.isEmpty else { return [] }
        var out: [Float] = [Float(effects.count)]
        func signed(_ v: Float) -> [Float] { [max(v, 0), max(-v, 0)] }
        for effect in effects {
            out += [effect.blur, Float((effect.isLinear ? 1 : 0) + (effect.drawsSource ? 2 : 0)), Float(effect.shadows.count)]
            for shadow in effect.shadows {
                out += signed(shadow.dx) + signed(shadow.dy)
                out += [shadow.blur, Float(shadow.color >> 16), Float(shadow.color & 0xffff)]
                out.append(Float((shadow.isInner ? 1 : 0) + (shadow.isSolid ? 2 : 0) + (shadow.isCutOut ? 4 : 0)))
            }
        }
        let used = nodes.indices.filter { nodes[$0].effect >= 0 }
        out.append(Float(used.count))
        for index in used { out += [Float(index), Float(nodes[index].effect)] }
        return out + [Float(out.count)] + mark
    }

    static func unpack(_ content: inout VectorContent) {
        let list = content.dashes
        guard list.count > mark.count + 1, Array(list.suffix(mark.count)) == mark else { return }
        let last = list.count - mark.count - 1
        guard let count = whole(list[last]), count > 0, count <= last else { return }
        var at = last - count
        let start = at
        func next() -> Float? {
            guard at < last else { return nil }
            defer { at += 1 }
            return list[at]
        }
        func number() -> Int? { next().flatMap(whole) }
        func signed() -> Float? {
            guard let up = next(), let down = next() else { return nil }
            return up - down
        }
        guard let effectCount = number(), effectCount <= count else { return }
        var effects: [VectorEffect] = [], used: [(node: Int, effect: Int)] = []
        for _ in 0..<effectCount {
            guard let blur = next(), let flags = number(), let shadowCount = number(), shadowCount <= maxShadows else { return }
            var effect = VectorEffect()
            (effect.blur, effect.isLinear, effect.drawsSource) = (blur, flags & 1 != 0, flags & 2 != 0)
            for _ in 0..<shadowCount {
                var shadow = VectorShadow()
                guard let dx = signed(), let dy = signed(), let blur = next(), let high = number(), let low = number(), let kind = number(), high <= 0xffff, low <= 0xffff else { return }
                (shadow.dx, shadow.dy, shadow.blur, shadow.color) = (dx, dy, blur, UInt32(high) << 16 | UInt32(low))
                (shadow.isInner, shadow.isSolid, shadow.isCutOut) = (kind & 1 != 0, kind & 2 != 0, kind & 4 != 0)
                effect.shadows.append(shadow)
            }
            effects.append(effect)
        }
        guard let usedCount = number(), usedCount <= count else { return }
        for _ in 0..<usedCount {
            guard let node = number(), let effect = number(), content.nodes.indices.contains(node), content.nodes[node].group, effect < effects.count else { return }
            used.append((node, effect))
        }
        guard at == last else { return }
        content.dashes = Array(list[..<start])
        content.effects = effects
        for (node, effect) in used { content.nodes[node].effect = Int32(effect) }
    }

    private static func whole(_ value: Float) -> Int? { value >= 0 && value < 1e7 && value == value.rounded() ? Int(value) : nil }
}

public struct VectorEffectPixels {
    public static let maxPixels = 1 << 26
    private static let maxDeviation: Float = 256

    public var bgra: [UInt8]
    public let width: Int
    public let height: Int

    public init?(bgra: [UInt8], width: Int, height: Int) {
        guard width > 0, height > 0, width <= 1 << 14, height <= 1 << 14, bgra.count == width * height * 4 else { return nil }
        (self.bgra, self.width, self.height) = (bgra, width, height)
    }

    public mutating func apply(_ effect: VectorEffect, at place: CGAffineTransform) {
        let scale = Float(abs(place.a * place.d - place.b * place.c).squareRoot())
        guard scale.isFinite, scale > 0 else { return }
        let alpha = (0..<width * height).map { Float(bgra[$0 * 4 + 3]) / 255 }
        var out = [[Float]](repeating: [Float](repeating: 0, count: width * height), count: 4)
        func add(_ coverage: [Float], _ color: UInt32) {
            let strength = Float(color & 0xff) / 255
            let shades: [Float] = [color >> 8, color >> 16, color >> 24].map { Float($0 & 0xff) / 255 } + [1]
            for channel in 0..<4 {
                let shade = shades[channel]
                for i in coverage.indices {
                    let top = coverage[i] * strength
                    out[channel][i] = top * shade + out[channel][i] * (1 - top)
                }
            }
        }
        func coverage(_ shadow: VectorShadow) -> (base: [Float], moved: [Float]) {
            let base = shadow.isSolid ? alpha.map { min(1, $0 * 127) } : alpha
            let dx = Float(place.a) * shadow.dx + Float(place.c) * shadow.dy, dy = Float(place.b) * shadow.dx + Float(place.d) * shadow.dy
            return (base, blurred(shifted(base, dx, dy), shadow.blur * scale))
        }
        for shadow in effect.shadows where !shadow.isInner {
            let (base, moved) = coverage(shadow)
            add(shadow.isCutOut ? zip(moved, base).map { $0 * (1 - $1) } : moved, shadow.color)
        }
        if effect.drawsSource {
            for channel in 0..<4 {
                for i in alpha.indices { out[channel][i] = Float(bgra[i * 4 + channel]) / 255 + out[channel][i] * (1 - alpha[i]) }
            }
        }
        for shadow in effect.shadows where shadow.isInner {
            let (base, moved) = coverage(shadow)
            add(zip(base, moved).map { max(0, $0 - $1) }, shadow.color)
        }
        if effect.blur > 0 {
            if effect.isLinear { convert(&out, Self.linear) }
            for channel in 0..<4 { out[channel] = blurred(out[channel], effect.blur * scale) }
            if effect.isLinear { convert(&out, Self.encoded) }
        }
        for i in alpha.indices {
            let top = min(1, max(0, out[3][i]))
            for channel in 0..<4 { bgra[i * 4 + channel] = UInt8((min(top, max(0, out[channel][i])) * 255).rounded()) }
        }
    }

    private func convert(_ out: inout [[Float]], _ change: (Float) -> Float) {
        for i in out[3].indices where out[3][i] > 0 {
            for channel in 0..<3 { out[channel][i] = change(min(1, out[channel][i] / out[3][i])) * out[3][i] }
        }
    }

    private static func linear(_ v: Float) -> Float { LoomLinearGray.decode(v) }
    private static func encoded(_ v: Float) -> Float { LoomLinearGray.encode(v) }

    private func shifted(_ plane: [Float], _ dx: Float, _ dy: Float) -> [Float] {
        guard dx != 0 || dy != 0 else { return plane }
        guard abs(dx) < Float(width), abs(dy) < Float(height) else { return [Float](repeating: 0, count: plane.count) }
        let left = Int(dx.rounded(.down)), top = Int(dy.rounded(.down)), x = dx - Float(left), y = dy - Float(top)
        var out = [Float](repeating: 0, count: plane.count)
        for row in max(0, top)..<height {
            for column in max(0, left)..<width {
                func at(_ c: Int, _ r: Int) -> Float { c >= 0 && r >= 0 && c < width && r < height ? plane[r * width + c] : 0 }
                let c = column - left, r = row - top
                let near: Float = at(c, r) * (1 - x) + at(c - 1, r) * x
                let far: Float = at(c, r - 1) * (1 - x) + at(c - 1, r - 1) * x
                out[row * width + column] = near * (1 - y) + far * y
            }
        }
        return out
    }

    private func blurred(_ plane: [Float], _ deviation: Float) -> [Float] {
        let deviation = min(deviation, Self.maxDeviation)
        guard deviation > 0.01 else { return plane }
        guard deviation < 2 else {
            let size = Int(deviation * 1.879_971_2 + 0.5)
            let shifts = size % 2 == 1 ? [(size / 2, size / 2), (size / 2, size / 2), (size / 2, size / 2)] : [(size / 2, size / 2 - 1), (size / 2 - 1, size / 2), (size / 2, size / 2)]
            return shifts.reduce(plane) { averaged($0, $1.0, $1.1) }
        }
        let reach = Int((deviation * 3).rounded(.up))
        var kernel = (0...reach).map { exp(-Float($0 * $0) / (2 * deviation * deviation)) }
        let total = kernel[0] + 2 * kernel.dropFirst().reduce(0, +)
        for i in kernel.indices { kernel[i] /= total }
        return convolved(convolved(plane, kernel, width, 1, height, width), kernel, height, width, width, 1)
    }

    private func convolved(_ plane: [Float], _ kernel: [Float], _ count: Int, _ step: Int, _ lines: Int, _ stride: Int) -> [Float] {
        var out = plane
        for line in 0..<lines {
            let start = line * stride
            for i in 0..<count {
                var sum = plane[start + i * step] * kernel[0]
                for k in 1..<kernel.count {
                    if i >= k { sum += plane[start + (i - k) * step] * kernel[k] }
                    if i + k < count { sum += plane[start + (i + k) * step] * kernel[k] }
                }
                out[start + i * step] = sum
            }
        }
        return out
    }

    private func averaged(_ plane: [Float], _ before: Int, _ after: Int) -> [Float] {
        let share = 1 / Float(before + after + 1)
        var out = plane
        func pass(_ source: [Float], _ target: inout [Float], _ count: Int, _ step: Int, _ lines: Int, _ stride: Int) {
            for line in 0..<lines {
                let start = line * stride
                var sum: Float = 0
                for i in 0..<min(after, count) { sum += source[start + i * step] }
                for i in 0..<count {
                    if i + after < count { sum += source[start + (i + after) * step] }
                    target[start + i * step] = max(0, sum) * share
                    if i >= before { sum -= source[start + (i - before) * step] }
                }
            }
        }
        pass(plane, &out, width, 1, height, width)
        let across = out
        pass(across, &out, height, width, width, 1)
        return out
    }
}
