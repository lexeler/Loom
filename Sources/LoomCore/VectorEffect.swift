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
    public static let largestGroup = 3_145_728

    /// How much one pixel of a group costs: 1 for the group, 1 more for each shadow and 3 more for a blur, which has four channels and may be in linear light.
    static func work(_ effect: VectorEffect) -> Int { 1 + effect.shadows.count + (effect.blur > 0 ? 3 : 0) }
    public static func largestArea(of effect: VectorEffect) -> Int { min(largestGroup, whole / work(effect)) }

    public private(set) var left: Int

    public init(left: Int = whole) { self.left = left }

    public mutating func spend(_ effect: VectorEffect, width: Int, height: Int, picture: Int = 0) -> Bool {
        let share = max(0, picture) / 16
        let (area, isTooLarge) = width.multipliedReportingOverflow(by: height)
        let work = Self.work(effect)
        guard width > 0, height > 0, !isTooLarge, area <= Self.largestGroup, share <= left, area <= (left - share) / work else { return false }
        left -= area * work + share
        return true
    }
}

private protocol EffectLane {
    static var empty: Self { get }
    static func + (a: Self, b: Self) -> Self
    static func - (a: Self, b: Self) -> Self
    func scaled(_ factor: Float) -> Self
    var notBelowZero: Self { get }
}

extension Float: EffectLane {
    fileprivate static var empty: Float { 0 }
    fileprivate func scaled(_ factor: Float) -> Float { self * factor }
    fileprivate var notBelowZero: Float { self > 0 ? self : 0 }
}

extension SIMD4: EffectLane where Scalar == Float {
    fileprivate static var empty: SIMD4<Float> { .zero }
    fileprivate func scaled(_ factor: Float) -> SIMD4<Float> { self * factor }
    fileprivate var notBelowZero: SIMD4<Float> { pointwiseMax(self, .zero) }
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
        var out = [SIMD4<Float>](repeating: .zero, count: width * height)
        for shadow in effect.shadows where !shadow.isInner {
            let base = coverage(shadow), ink = Self.ink(shadow.color)
            var moved = shifted(base, shadow, place)
            blur(&moved, shadow.blur * scale)
            for i in out.indices {
                let shown = shadow.isCutOut ? moved[i] * (1 - base[i]) : moved[i]
                out[i] = SIMD4(repeating: shown) * ink + out[i] * (1 - shown * ink.w)
            }
        }
        if effect.drawsSource {
            for i in out.indices {
                let source = pixel(i)
                out[i] = source + out[i] * (1 - source.w)
            }
        }
        for shadow in effect.shadows where shadow.isInner {
            let base = coverage(shadow), ink = Self.ink(shadow.color)
            var moved = shifted(base, shadow, place)
            blur(&moved, shadow.blur * scale)
            for i in out.indices {
                let covered = base[i] - moved[i]
                let shown = covered > 0 ? covered : 0
                out[i] = SIMD4(repeating: shown) * ink + out[i] * (1 - shown * ink.w)
            }
        }
        if effect.blur > 0 {
            if effect.isLinear { convert(&out, LoomLinearGray.decode) }
            blur(&out, effect.blur * scale)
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

    private func pixel(_ i: Int) -> SIMD4<Float> {
        let at = i * 4
        return SIMD4<Float>(SIMD4<UInt8>(bgra[at], bgra[at + 1], bgra[at + 2], bgra[at + 3])) / 255
    }

    private func coverage(_ shadow: VectorShadow) -> [Float] {
        (0..<width * height).map { i in
            let alpha = pixel(i).w
            return shadow.isSolid ? min(1, alpha * 127) : alpha
        }
    }

    private func convert(_ out: inout [SIMD4<Float>], _ change: (Float) -> Float) {
        for i in out.indices where out[i].w > 0 {
            let alpha = out[i].w
            for channel in 0..<3 { out[i][channel] = change(min(1, out[i][channel] / alpha)) * alpha }
        }
    }

    private func shifted(_ plane: [Float], _ shadow: VectorShadow, _ place: CGAffineTransform) -> [Float] {
        let offset = shadow.offset(at: place), dx = offset.x, dy = offset.y
        guard dx != 0 || dy != 0 else { return plane }
        var out = [Float](repeating: 0, count: plane.count)
        guard abs(dx) < Float(width), abs(dy) < Float(height) else { return out }
        let left = Int(dx.rounded(.down)), top = Int(dy.rounded(.down)), x = dx - Float(left), y = dy - Float(top)
        func at(_ column: Int, _ row: Int) -> Float {
            column >= 0 && row >= 0 && column < width && row < height ? plane[row * width + column] : 0
        }
        for row in max(0, top)..<height {
            for column in max(0, left)..<width {
                let c = column - left, r = row - top
                let near: Float = at(c, r) * (1 - x) + at(c - 1, r) * x
                let far: Float = at(c, r - 1) * (1 - x) + at(c - 1, r - 1) * x
                out[row * width + column] = near * (1 - y) + far * y
            }
        }
        return out
    }

    private func blur<Lane: EffectLane>(_ plane: inout [Lane], _ deviation: Float) {
        let deviation = min(deviation, VectorEffect.maxDeviation)
        guard deviation > 0.01 else { return }
        if deviation < 2 {
            let reach = Int((deviation * 3).rounded(.up))
            var kernel = (0...reach).map { exp(-Float($0 * $0) / (2 * deviation * deviation)) }
            let total = kernel[0] + 2 * kernel.dropFirst().reduce(0, +)
            for i in kernel.indices { kernel[i] /= total }
            for isAcross in [true, false] {
                eachLine(&plane, isAcross: isAcross) { line, out in
                    for i in line.indices {
                        var sum = line[i].scaled(kernel[0])
                        for k in 1..<kernel.count {
                            if i >= k { sum = sum + line[i - k].scaled(kernel[k]) }
                            if i + k < line.count { sum = sum + line[i + k].scaled(kernel[k]) }
                        }
                        out[i] = sum
                    }
                }
            }
            return
        }
        let size = Int(deviation * 1.879_971_2 + 0.5), half = size / 2
        let windows = size % 2 == 1 ? [(half, half), (half, half), (half, half)] : [(half, half - 1), (half - 1, half), (half, half)]
        for (before, after) in windows {
            let share = 1 / Float(before + after + 1)
            for isAcross in [true, false] {
                eachLine(&plane, isAcross: isAcross) { line, out in
                    var sum = Lane.empty
                    for i in 0..<min(after, line.count) { sum = sum + line[i] }
                    for i in line.indices {
                        if i + after < line.count { sum = sum + line[i + after] }
                        out[i] = sum.notBelowZero.scaled(share)
                        if i >= before { sum = sum - line[i - before] }
                    }
                }
            }
        }
    }

    private func eachLine<Lane: EffectLane>(_ plane: inout [Lane], isAcross: Bool, _ work: (_ line: [Lane], _ out: inout [Lane]) -> Void) {
        let length = isAcross ? width : height
        var line = [Lane](repeating: .empty, count: length), out = line
        if isAcross {
            for start in stride(from: 0, to: plane.count, by: width) {
                for i in 0..<length { line[i] = plane[start + i] }
                work(line, &out)
                for i in 0..<length { plane[start + i] = out[i] }
            }
            return
        }
        var columns = [Lane](repeating: .empty, count: length * Self.columnsAtOnce)
        for first in stride(from: 0, to: width, by: Self.columnsAtOnce) {
            let count = min(Self.columnsAtOnce, width - first)
            for row in 0..<length {
                for column in 0..<count { columns[column * length + row] = plane[row * width + first + column] }
            }
            for column in 0..<count {
                for i in 0..<length { line[i] = columns[column * length + i] }
                work(line, &out)
                for i in 0..<length { columns[column * length + i] = out[i] }
            }
            for row in 0..<length {
                for column in 0..<count { plane[row * width + first + column] = columns[column * length + row] }
            }
        }
    }

    private static let columnsAtOnce = 32
}
