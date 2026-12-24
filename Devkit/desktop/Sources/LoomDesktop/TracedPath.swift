import CLoomHost
import Foundation

struct KeptPath {
    var name: UInt64 = 0
    var place = Affine()
    static let reach = 256.0

    static func draw(_ kept: KeptPath?, _ c: Canvas, _ color: UInt32, _ trace: () -> Void) -> KeptPath {
        if let kept, kept.name != 0, let by = kept.move(to: c), loom_path_again(kept.name, color, by.x, by.y) { return kept }
        loom_path_begin()
        trace()
        return KeptPath(name: loom_path_kept(), place: c.t)
    }

    private func move(to c: Canvas) -> (x: Double, y: Double)? {
        let t = c.t, x = t.tx - place.tx, y = t.ty - place.ty
        guard t.a == place.a, t.b == place.b, t.c == place.c, t.d == place.d, Self.isNear(x * c.scale), Self.isNear(y * c.scale) else { return nil }
        return (x, y)
    }

    private static func isNear(_ pixels: Double) -> Bool { abs(pixels) <= reach && abs(pixels - pixels.rounded()) < 1 / 1024 }

    static func cell(_ pixels: Double) -> [Int] {
        guard abs(pixels) < 1e9 else { return [] }
        return [Int((pixels / reach).rounded(.down)), Int((pixels * 1024).rounded()) & 1023]
    }
}

struct TracedPath {
    let size: CGSize
    var fill = KeptPath()
    var stroke = KeptPath()
}
