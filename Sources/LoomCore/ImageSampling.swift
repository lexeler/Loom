import Foundation
import LoomGeometry

public enum LoomImageSampling: String {
    case nearest
    case linear
    case trilinear

    public enum Step: Hashable {
        case enlarge(Int)
        case halve(Int)
    }

    private static let largestFactor = 64
    private static let pixelLimit = 1 << 24

    public init(_ name: String) { self = Self(rawValue: name) ?? .linear }

    public func step(width: Int, height: Int, shown: CGSize) -> Step? {
        guard width > 0, height > 0, shown.width > 0, shown.height > 0, shown.width.isFinite, shown.height.isFinite else { return nil }
        let across = Double(shown.width) / Double(width), down = Double(shown.height) / Double(height)
        switch self {
        case .linear: return nil
        case .nearest:
            var factor = 1
            while Double(factor) < max(across, down) - 0.001, factor < Self.largestFactor, width * height <= Self.pixelLimit / (factor * factor * 4) { factor *= 2 }
            return factor > 1 ? .enlarge(factor) : nil
        case .trilinear:
            var times = 0
            while max(across, down) * Double(2 << times) <= 1.001, min(width, height) >> (times + 1) > 0 { times += 1 }
            return times > 0 ? .halve(times) : nil
        }
    }

    public static func apply(_ step: Step, to pixels: [UInt8], width: Int, height: Int) -> (pixels: [UInt8], width: Int)? {
        guard width > 0, height > 0, pixels.count == width * height * 4 else { return nil }
        switch step {
        case let .enlarge(factor):
            return factor > 0 ? (enlarged(pixels, width, height, factor), width * factor) : nil
        case let .halve(times):
            var made = (pixels: pixels, width: width, height: height)
            for _ in 0..<times where made.width > 1 && made.height > 1 { made = halved(made.pixels, made.width, made.height) }
            return (made.pixels, made.width)
        }
    }

    public static func nearest(pixels: [UInt8], width: Int, height: Int, to targetWidth: Int, height targetHeight: Int) -> (pixels: [UInt8], width: Int)? {
        guard width > 0, height > 0, targetWidth > 0, targetHeight > 0, pixels.count == width * height * 4,
              targetWidth <= Self.pixelLimit / 4 / targetHeight else { return nil }
        var made: [UInt8] = []
        made.reserveCapacity(targetWidth * targetHeight * 4)
        let columns = (0..<targetWidth).map { min(width - 1, (2 * $0 + 1) * width / (2 * targetWidth)) * 4 }
        var line = [UInt8](repeating: 0, count: targetWidth * 4), drawn = -1
        for y in 0..<targetHeight {
            let source = min(height - 1, (2 * y + 1) * height / (2 * targetHeight))
            if source != drawn {
                pick(columns, from: pixels, at: source * width * 4, into: &line)
                drawn = source
            }
            made.append(contentsOf: line)
        }
        return (made, targetWidth)
    }

    private static func pick(_ columns: [Int], from pixels: [UInt8], at start: Int, into line: inout [UInt8]) {
        for x in 0..<min(columns.count, line.count / 4) {
            let color = pixel(pixels, start &+ columns[x])
            line[x &* 4] = UInt8(truncatingIfNeeded: color)
            line[x &* 4 &+ 1] = UInt8(truncatingIfNeeded: color >> 8)
            line[x &* 4 &+ 2] = UInt8(truncatingIfNeeded: color >> 16)
            line[x &* 4 &+ 3] = UInt8(truncatingIfNeeded: color >> 24)
        }
    }

    @inline(__always)
    private static func pixel(_ pixels: [UInt8], _ start: Int) -> UInt32 {
        precondition(start >= 0 && start < pixels.count - 3)
        let red = UInt32(pixels[start]), green = UInt32(pixels[start &+ 1])
        let blue = UInt32(pixels[start &+ 2]), alpha = UInt32(pixels[start &+ 3])
        return red | green << 8 | blue << 16 | alpha << 24
    }

    @inline(__always)
    private static func pair(_ pixels: [UInt8], _ start: Int) -> UInt64 {
        precondition(start >= 0 && start < pixels.count - 7)
        return UInt64(pixel(pixels, start)) | UInt64(pixel(pixels, start &+ 4)) << 32
    }

    @inline(__always)
    private static func put(_ pixel: UInt32, _ made: inout [UInt8], _ start: Int) {
        precondition(start >= 0 && start < made.count - 3)
        made[start] = UInt8(truncatingIfNeeded: pixel)
        made[start &+ 1] = UInt8(truncatingIfNeeded: pixel >> 8)
        made[start &+ 2] = UInt8(truncatingIfNeeded: pixel >> 16)
        made[start &+ 3] = UInt8(truncatingIfNeeded: pixel >> 24)
    }

    private static func enlarged(_ pixels: [UInt8], _ width: Int, _ height: Int, _ factor: Int) -> [UInt8] {
        var made: [UInt8] = []
        made.reserveCapacity(pixels.count * factor * factor)
        var row = [UInt8](repeating: 0, count: width * factor * 4)
        for y in 0..<height {
            var place = 0
            for x in 0..<width {
                let color = pixel(pixels, (y * width + x) * 4)
                for _ in 0..<factor {
                    put(color, &row, place)
                    place += 4
                }
            }
            for _ in 0..<factor { made.append(contentsOf: row) }
        }
        return made
    }

    private static func halved(_ pixels: [UInt8], _ width: Int, _ height: Int) -> (pixels: [UInt8], width: Int, height: Int) {
        let across = width / 2, down = height / 2
        var made = [UInt8](repeating: 0, count: across * down * 4)
        for y in 0..<down {
            let even = y == down - 1 && height % 2 == 1 ? 0 : across - width % 2, target = y * across * 4
            average(even, of: pixels, at: y * 2 * width * 4, stride: width * 4, into: &made, at: target)
            for x in even..<across { edge(pixels, width, height, x, y, &made, target + x * 4) }
        }
        return (made, across, down)
    }

    private static func average(_ count: Int, of pixels: [UInt8], at start: Int, stride: Int, into made: inout [UInt8], at target: Int) {
        let mask: UInt64 = 0x00FF_00FF_00FF_00FF
        for x in 0..<count {
            let above = pair(pixels, start &+ x &* 8), below = pair(pixels, start &+ stride &+ x &* 8)
            let even = (above & mask) &+ (below & mask), odd = (above >> 8 & mask) &+ (below >> 8 & mask)
            let first = (even &+ even >> 32 &+ 0x0002_0002) >> 2, second = (odd &+ odd >> 32 &+ 0x0002_0002) >> 2
            let place = target &+ x &* 4
            made[place] = UInt8(truncatingIfNeeded: first)
            made[place &+ 1] = UInt8(truncatingIfNeeded: second)
            made[place &+ 2] = UInt8(truncatingIfNeeded: first >> 16)
            made[place &+ 3] = UInt8(truncatingIfNeeded: second >> 16)
        }
    }

    private static func edge(_ pixels: [UInt8], _ width: Int, _ height: Int, _ x: Int, _ y: Int, _ made: inout [UInt8], _ target: Int) {
        let rows = y * 2..<(y == height / 2 - 1 ? height : y * 2 + 2), columns = x * 2..<(x == width / 2 - 1 ? width : x * 2 + 2)
        let count = UInt32(rows.count * columns.count), mask: UInt32 = 0x00FF_00FF
        var even = count / 2 * 0x0001_0001, odd = even
        for row in rows {
            var start = (row * width + columns.lowerBound) * 4
            for _ in columns {
                let color = pixel(pixels, start)
                even &+= color & mask
                odd &+= color >> 8 & mask
                start += 4
            }
        }
        let red = (even & 0xFFFF) / count, green = (odd & 0xFFFF) / count
        let blue = (even >> 16) / count, alpha = (odd >> 16) / count
        put(red | green << 8 | blue << 16 | alpha << 24, &made, target)
    }
}
