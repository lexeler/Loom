import Foundation
import LoomCore

enum Shot {
    private static let start = Date().timeIntervalSince1970.rounded(.down)
    static var date: Double { start + Desktop.ahead }
    static var random = ShotRandom()
    static var clock = Clock()

    static func begin() {
        GlassHost.capturing = true
        (random, clock) = (ShotRandom(), Clock())
        clock.advance(to: Desktop.ahead)
        LoomStandardLibrary.hostTime = LoomHostTime(now: { clock.now }, date: { date }, wait: { clock.schedule($0, $1) })
    }

    static func end() {
        GlassHost.capturing = false
        LoomStandardLibrary.hostTime = nil
    }
}

struct ShotRandom: RandomNumberGenerator {
    private var state: UInt64 = 0

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
        return z ^ z >> 31
    }
}
