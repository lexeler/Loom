import Foundation

struct LoomBitmapPlan {
    static let ownedLimit = 32 << 10

    let bytesPerRow: Int
    let reusesSurface: Bool

    init?(width: Int, height: Int, bitsPerComponent: Int = 8) {
        let bytesPerPixel = bitsPerComponent == 16 ? 8 : 4
        guard width > 0, height > 0, width <= Int(Int32.max) / bytesPerPixel else { return nil }
        let row = LoomBitmapPlan.rowBytes(width, bytesPerPixel: bytesPerPixel)
        let (total, overflow) = row.multipliedReportingOverflow(by: height)
        guard !overflow, bitsPerComponent == 8 || bitsPerComponent == 16 else { return nil }
        bytesPerRow = row
        reusesSurface = total < LoomBitmapPlan.ownedLimit
    }

    static func rowBytes(_ width: Int, bytesPerPixel: Int = 4) -> Int {
        (width * bytesPerPixel + 63) & ~63
    }

    static func canvasWidth(_ width: Int, height: Int, sharingStride: Bool) -> Int {
        guard sharingStride, width > 0, width < ownedLimit / 4, height > 0, height <= (ownedLimit - 1) / rowBytes(width) else { return width }
        return rowBytes(width) / 4
    }

    static func side(_ points: CGFloat, scale: CGFloat) -> Int {
        max(1, Int(max(1, points) * scale))
    }

    static func holds(_ byteCount: Int, width: Int, height: Int, bytesPerRow: Int) -> Bool {
        width > 0 && height > 0 && bytesPerRow / 4 >= width && byteCount / bytesPerRow >= height
    }

    static func offset(of point: CGPoint, scale: CGFloat, width: Int, height: Int, bytesPerRow: Int) -> Int? {
        let x = point.x * scale, y = point.y * scale
        guard x >= 0, x < CGFloat(width), y >= 0, y < CGFloat(height) else { return nil }
        return Int(y) * bytesPerRow + Int(x) * 4
    }
}

struct LoomLineExtent: Equatable {
    var width: CGFloat
    var ascent: CGFloat
    var descent: CGFloat

    var height: CGFloat { ascent + descent }
}

struct LoomLineBitmapPlan: Equatable {
    let scale: CGFloat
    let width: Int
    let height: Int

    init(_ line: LoomLineExtent, scale: CGFloat) {
        let scale = max(1, scale)
        func side(_ points: CGFloat) -> Int { max(1, Int((points * scale).rounded(.up))) }
        self.scale = scale
        width = side(line.width)
        height = side(line.height)
    }

    var size: CGSize { CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) }
}

final class LoomBitmapPool<Key: Hashable, Surface> {
    final class Slot {
        let key: Key
        fileprivate var surfaces: [Surface] = []

        fileprivate init(_ key: Key) { self.key = key }
    }

    private let lock = NSLock()
    private let limit: Int
    private let perSlot: Int
    private var slots: [Key: Slot] = [:]
    private var recent: Slot?

    init(limit: Int, perSlot: Int = 4) {
        self.limit = limit
        self.perSlot = max(1, perSlot)
    }

    func take(_ key: Key) -> (slot: Slot, surface: Surface?) {
        lock.lock()
        defer { lock.unlock() }
        let slot: Slot
        if let recent, recent.key == key {
            slot = recent
        } else if let known = slots[key] {
            slot = known
            recent = known
        } else {
            if slots.count >= limit { slots.removeAll(keepingCapacity: true) }
            slot = Slot(key)
            slots[key] = slot
            recent = slot
        }
        return (slot, slot.surfaces.popLast())
    }

    func put(_ surface: Surface, in slot: Slot) {
        lock.lock()
        if slot.surfaces.count < perSlot { slot.surfaces.append(surface) }
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        slots.removeAll(keepingCapacity: false)
        recent = nil
        lock.unlock()
    }
}
