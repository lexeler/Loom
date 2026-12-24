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

    func offset(at place: CGAffineTransform) -> SIMD2<Float> {
        let across = SIMD2(Float(place.a), Float(place.b)) * dx
        return across + SIMD2(Float(place.c), Float(place.d)) * dy
    }
}

public struct VectorEffect: Hashable {
    public static let maxShadows = 8
    public static let maxBlur: Float = 1e4

    public var blur: Float = 0
    public var isLinear = false
    public var drawsSource = true
    public var shadows: [VectorShadow] = []

    public init() {}

    static let maxDeviation: Float = 256

    public static func scale(of place: CGAffineTransform) -> Float {
        let scale = Float(abs(place.a * place.d - place.b * place.c).squareRoot())
        return scale.isFinite ? scale : 0
    }

    public func reach(at place: CGAffineTransform) -> Float {
        let scale = Self.scale(of: place)
        func spread(_ blur: Float) -> Float { 3 * min(blur * scale, Self.maxDeviation) }
        let far = shadows.map { shadow -> Float in
            let offset = shadow.offset(at: place)
            return max(abs(offset.x), abs(offset.y)) + spread(shadow.blur)
        }
        return (far.max() ?? 0) + spread(blur)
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

public struct VectorEffectBudget {
    public static let whole = 1 << 24
    public static let largestGroup = 1 << 22

    public private(set) var left: Int

    public init(left: Int = whole) { self.left = left }

    public mutating func spend(_ effect: VectorEffect, width: Int, height: Int, picture: Int = 0) -> Bool {
        let share = max(0, picture) / 16
        let (area, isTooLarge) = width.multipliedReportingOverflow(by: height)
        let layers = effect.shadows.count + 1
        guard width > 0, height > 0, !isTooLarge, area <= Self.largestGroup, share <= left, area <= (left - share) / layers else { return false }
        left -= area * layers + share
        return true
    }
}

public struct VectorEffectPixels {
    public var bgra: [UInt8]
    public let width: Int
    public let height: Int

    public init?(bgra: [UInt8], width: Int, height: Int) {
        guard width > 0, height > 0, width <= 1 << 14, height <= 1 << 14, bgra.count == width * height * 4 else { return nil }
        (self.bgra, self.width, self.height) = (bgra, width, height)
    }

    public mutating func apply(_ effect: VectorEffect, at place: CGAffineTransform) {
        let scale = VectorEffect.scale(of: place)
        guard scale > 0 else { return }
        let source = (0..<width * height).map { i -> SIMD4<Float> in
            let at = i * 4
            let bytes = SIMD4<UInt8>(bgra[at], bgra[at + 1], bgra[at + 2], bgra[at + 3])
            return SIMD4<Float>(bytes) / 255
        }
        var out = [SIMD4<Float>](repeating: .zero, count: source.count)
        for shadow in effect.shadows where !shadow.isInner {
            let base = coverage(source, shadow), ink = Self.ink(shadow.color)
            let moved = blurred(shifted(base, shadow, place), shadow.blur * scale)
            for i in out.indices {
                let shown = shadow.isCutOut ? moved[i] * (1 - base[i]) : moved[i]
                out[i] = shown * ink + out[i] * (1 - shown * ink.w)
            }
        }
        if effect.drawsSource {
            for i in out.indices { out[i] = source[i] + out[i] * (1 - source[i].w) }
        }
        for shadow in effect.shadows where shadow.isInner {
            let base = coverage(source, shadow), ink = Self.ink(shadow.color)
            let moved = blurred(shifted(base, shadow, place), shadow.blur * scale)
            for i in out.indices {
                let shown = pointwiseMax(base[i] - moved[i], SIMD4<Float>.zero)
                out[i] = shown * ink + out[i] * (1 - shown * ink.w)
            }
        }
        if effect.blur > 0 {
            if effect.isLinear { convert(&out, LoomLinearGray.decode) }
            out = blurred(out, effect.blur * scale)
            if effect.isLinear { convert(&out, LoomLinearGray.encode) }
        }
        for i in out.indices {
            let top = min(1, max(0, out[i].w))
            let color = out[i].clamped(lowerBound: SIMD4<Float>.zero, upperBound: SIMD4<Float>(repeating: top)) * 255
            let bytes = color.rounded(.toNearestOrAwayFromZero)
            for channel in 0..<4 { bgra[i * 4 + channel] = UInt8(bytes[channel]) }
        }
    }

    private static func ink(_ color: UInt32) -> SIMD4<Float> {
        let strength = Float(color & 0xff) / 255
        let blue = Float((color >> 8) & 0xff), green = Float((color >> 16) & 0xff), red = Float(color >> 24)
        return SIMD4(SIMD3(blue, green, red) / 255 * strength, strength)
    }

    private func coverage(_ source: [SIMD4<Float>], _ shadow: VectorShadow) -> [SIMD4<Float>] {
        source.map { SIMD4(repeating: shadow.isSolid ? min(1, $0.w * 127) : $0.w) }
    }

    private func convert(_ out: inout [SIMD4<Float>], _ change: (Float) -> Float) {
        for i in out.indices where out[i].w > 0 {
            let alpha = out[i].w
            for channel in 0..<3 { out[i][channel] = change(min(1, out[i][channel] / alpha)) * alpha }
        }
    }

    private func shifted(_ plane: [SIMD4<Float>], _ shadow: VectorShadow, _ place: CGAffineTransform) -> [SIMD4<Float>] {
        let offset = shadow.offset(at: place), dx = offset.x, dy = offset.y
        guard dx != 0 || dy != 0 else { return plane }
        var out = [SIMD4<Float>](repeating: .zero, count: plane.count)
        guard abs(dx) < Float(width), abs(dy) < Float(height) else { return out }
        let left = Int(dx.rounded(.down)), top = Int(dy.rounded(.down)), x = dx - Float(left), y = dy - Float(top)
        func at(_ column: Int, _ row: Int) -> SIMD4<Float> {
            column >= 0 && row >= 0 && column < width && row < height ? plane[row * width + column] : .zero
        }
        for row in max(0, top)..<height {
            for column in max(0, left)..<width {
                let c = column - left, r = row - top
                let near: SIMD4<Float> = at(c, r) * (1 - x) + at(c - 1, r) * x
                let far: SIMD4<Float> = at(c, r - 1) * (1 - x) + at(c - 1, r - 1) * x
                out[row * width + column] = near * (1 - y) + far * y
            }
        }
        return out
    }

    private func blurred(_ plane: [SIMD4<Float>], _ deviation: Float) -> [SIMD4<Float>] {
        let deviation = min(deviation, VectorEffect.maxDeviation)
        guard deviation > 0.01 else { return plane }
        if deviation < 2 {
            let reach = Int((deviation * 3).rounded(.up))
            var kernel = (0...reach).map { exp(-Float($0 * $0) / (2 * deviation * deviation)) }
            let total = kernel[0] + 2 * kernel.dropFirst().reduce(0, +)
            for i in kernel.indices { kernel[i] /= total }
            return convolved(convolved(plane, kernel, isAcross: true), kernel, isAcross: false)
        }
        let size = Int(deviation * 1.879_971_2 + 0.5), half = size / 2
        let windows = size % 2 == 1 ? [(half, half), (half, half), (half, half)] : [(half, half - 1), (half - 1, half), (half, half)]
        return windows.reduce(plane) { averaged($0, $1.0, $1.1) }
    }

    private func convolved(_ plane: [SIMD4<Float>], _ kernel: [Float], isAcross: Bool) -> [SIMD4<Float>] {
        let step = isAcross ? 1 : width, count = isAcross ? width : height
        var out = plane
        for i in out.indices {
            let place = isAcross ? i % width : i / width
            var sum = plane[i] * kernel[0]
            for k in 1..<kernel.count {
                if place >= k { sum += plane[i - k * step] * kernel[k] }
                if place + k < count { sum += plane[i + k * step] * kernel[k] }
            }
            out[i] = sum
        }
        return out
    }

    private func averaged(_ plane: [SIMD4<Float>], _ before: Int, _ after: Int) -> [SIMD4<Float>] {
        let share = 1 / Float(before + after + 1)
        var across = plane, out = plane
        for row in 0..<height {
            let line = row * width
            var sum = SIMD4<Float>.zero
            for i in 0..<min(after, width) { sum += plane[line + i] }
            for i in 0..<width {
                if i + after < width { sum += plane[line + i + after] }
                across[line + i] = pointwiseMax(sum, SIMD4<Float>.zero) * share
                if i >= before { sum -= plane[line + i - before] }
            }
        }
        var sums = [SIMD4<Float>](repeating: .zero, count: width)
        for row in 0..<min(after, height) {
            for i in 0..<width { sums[i] += across[row * width + i] }
        }
        for row in 0..<height {
            let line = row * width
            if row + after < height {
                for i in 0..<width { sums[i] += across[line + after * width + i] }
            }
            for i in 0..<width { out[line + i] = pointwiseMax(sums[i], SIMD4<Float>.zero) * share }
            if row >= before {
                for i in 0..<width { sums[i] -= across[line - before * width + i] }
            }
        }
        return out
    }
}
