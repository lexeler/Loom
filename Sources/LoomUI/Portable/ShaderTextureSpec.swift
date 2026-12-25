import Foundation
import LoomCore

package final class LoomTextureReservation {
    private static let lock = NSLock()
    private static var used = 0
    static var allocated: Int {
        lock.lock()
        defer { lock.unlock() }
        return used
    }
    private let bytes: Int

    package init?(width: Int, height: Int, mipmapped: Bool = false) {
        guard LoomShaderTextureSpec.valid(width, height) else { return nil }
        let cost = width * height * (mipmapped ? 16 : 12) / 3
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard Self.used + cost <= 32 << 20 else { return nil }
        Self.used += cost
        bytes = cost
    }

    deinit {
        Self.lock.lock()
        Self.used -= bytes
        Self.lock.unlock()
    }
}
