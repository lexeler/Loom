import Foundation

enum LoomImageCorner: Int, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    private var trailing: Bool { self == .topRight || self == .bottomRight }
    private var bottom: Bool { self == .bottomLeft || self == .bottomRight }

    func radius(in options: LoomImageOptions) -> CGFloat {
        switch self {
        case .topLeft: return options.topLeft
        case .topRight: return options.topRight
        case .bottomLeft: return options.bottomLeft
        case .bottomRight: return options.bottomRight
        }
    }

    func pixels(in options: LoomImageOptions, scale: CGFloat) -> Int? {
        let radius = radius(in: options)
        guard radius > .ulpOfOne, let pixels = Int(exactly: (radius * scale).rounded(.towardZero)), pixels > 0 else { return nil }
        return pixels
    }

    func disc(radius: Int) -> CGRect {
        let r = CGFloat(radius)
        return CGRect(x: trailing ? -r : 0, y: bottom ? 0 : -r, width: r * 2, height: r * 2)
    }

    func placement(side: Int, width: Int, height: Int) -> (x: Int, y: Int, columns: Range<Int>, rows: Range<Int>)? {
        let x = trailing ? width - side : 0, y = bottom ? height - side : 0
        let columns = (max(0, -x), min(width - x, side)), rows = (max(0, -y), min(height - y, side))
        guard columns.0 < columns.1, rows.0 < rows.1 else { return nil }
        return (x, y, columns.0 ..< columns.1, rows.0 ..< rows.1)
    }
}

struct LoomImageCornerMask {
    let bytes: [UInt8]
    let side: Int
    let rowBytes: Int

    var isValid: Bool { side > 0 && rowBytes >= side * 4 && bytes.count / rowBytes >= side }
}

final class LoomImageCornerMasks {
    struct Key: Hashable {
        let corner: LoomImageCorner
        let radius: Int
    }

    private let lock = NSLock()
    private let limit: Int
    private var masks: [Key: LoomImageCornerMask] = [:]

    init(limit: Int = 64) { self.limit = limit }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return masks.count
    }

    func mask(_ corner: LoomImageCorner, radius: Int, make: (_ disc: CGRect) -> LoomImageCornerMask?) -> LoomImageCornerMask? {
        let key = Key(corner: corner, radius: radius)
        lock.lock()
        let known = masks[key]
        lock.unlock()
        if let known { return known }
        guard let made = make(corner.disc(radius: radius)) else { return nil }
        lock.lock()
        if masks.count >= limit { masks.removeAll() }
        masks[key] = made
        lock.unlock()
        return made
    }
}

enum LoomImageCorners {
    #if LOOM_PORTABLE
    typealias Pixels = [UInt8]
    #else
    typealias Pixels = Data
    #endif

    static func round(_ pixels: inout Pixels, width: Int, height: Int, rowBytes: Int, options: LoomImageOptions, scale: CGFloat,
                      mask: (LoomImageCorner, Int) -> LoomImageCornerMask?) {
        guard width > 0, height > 0, rowBytes >= width * 4, pixels.count / rowBytes >= height else { return }
        let shades = LoomImageCorner.allCases.compactMap { corner -> (LoomImageCorner, LoomImageCornerMask)? in
            guard let radius = corner.pixels(in: options, scale: scale), let mask = mask(corner, radius), mask.isValid else { return nil }
            return (corner, mask)
        }
        for (corner, mask) in shades {
            guard let place = corner.placement(side: mask.side, width: width, height: height) else { continue }
            #if LOOM_PORTABLE
            if #available(macOS 26, *) {
                var bytes = pixels.mutableSpan
                multiply(&bytes, rowBytes: rowBytes, by: mask, at: place)
                continue
            }
            #else
            if #available(macOS 10.14.4, *) {
                var bytes = pixels.mutableSpan
                multiply(&bytes, rowBytes: rowBytes, by: mask, at: place)
                continue
            }
            #endif
            let base = pixels.startIndex
            for row in place.rows {
                let target = (place.y + row) * rowBytes + place.x * 4, source = row * mask.rowBytes
                for column in place.columns {
                    let alpha = mask.bytes[source + column * 4 + 3]
                    for i in (base + target + column * 4) ..< (base + target + column * 4 + 4) { pixels[i] = multiplied(pixels[i], alpha) }
                }
            }
        }
    }

    @available(macOS 10.14.4, *)
    private static func multiply(_ bytes: inout MutableSpan<UInt8>, rowBytes: Int, by mask: LoomImageCornerMask, at place: (x: Int, y: Int, columns: Range<Int>, rows: Range<Int>)) {
        for row in place.rows {
            let target = (place.y + row) * rowBytes + place.x * 4, source = row * mask.rowBytes
            for column in place.columns {
                let alpha = mask.bytes[source + column * 4 + 3]
                if alpha == 255 { continue }
                let i = target + column * 4
                bytes[i] = multiplied(bytes[i], alpha)
                bytes[i + 1] = multiplied(bytes[i + 1], alpha)
                bytes[i + 2] = multiplied(bytes[i + 2], alpha)
                bytes[i + 3] = multiplied(bytes[i + 3], alpha)
            }
        }
    }

    @inline(__always) private static func multiplied(_ value: UInt8, _ alpha: UInt8) -> UInt8 {
        UInt8(UInt16(value) * UInt16(alpha) / 255)
    }
}
