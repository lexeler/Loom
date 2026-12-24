import LoomCore

enum ScenePluginPolicy {
    static func premultipliedClearRGBA(packedBGRA bg: UInt32) -> (r: Double, g: Double, b: Double, a: Double) {
        let a = Double(bg >> 24) / 255
        return (Double(bg & 255) / 255 * a, Double((bg >> 8) & 255) / 255 * a, Double((bg >> 16) & 255) / 255 * a, a)
    }

    static func backingScale(windowScale: Double?, screenScale: @autoclosure () -> Double?) -> Double {
        windowScale ?? screenScale() ?? 2
    }

    static func recentInput(now: Double, lastInteraction: Double, ambientAfter: Double) -> Bool {
        now - lastInteraction < ambientAfter
    }

    static func isInputActive(now: Double, lastInteraction: Double, ambientAfter: Double, pressing: Bool, hasKeysDown: Bool, gesture: Bool) -> Bool {
        recentInput(now: now, lastInteraction: lastInteraction, ambientAfter: ambientAfter) || pressing || hasKeysDown || gesture
    }

    static func wantsFullRate(input: Bool, pending: Bool, idleFps: Double, motion: @autoclosure () -> Bool) -> Bool {
        input || pending || (idleFps <= 0 && motion())
    }

    static let ambientFps: Double = 60
    static let ambientAfter: Double = 1.5

    static func idleFps(_ value: Value?) -> Double {
        guard let fps = value?.asDouble, fps.isFinite, fps > 0 else { return 0 }
        return min(fps, ambientFps).rounded()
    }

    static func targetFps(fullRate: Bool, idleFps: Double, ambientFps: Double) -> Double {
        fullRate ? 0 : (idleFps > 0 ? idleFps : ambientFps)
    }

    static func tickFps(_ value: Value?) -> Double {
        guard let fps = value?.asDouble, fps.isFinite, fps > 0 else { return 0 }
        return min(fps, 240)
    }

    static func tickInterval(limit: Double, tickFps: Double) -> Double {
        let rates = [limit, tickFps].filter { $0 > 0 }
        return rates.min().map { 1 / $0 * 0.999 } ?? 0
    }

    static func relaysDrawables(ticking: Bool, clockFps: Double) -> Bool {
        ticking && (clockFps <= 0 || clockFps > 60)
    }

    static func textureSize(width: Double, height: Double) -> (width: Int, height: Int) {
        (max(1, Int(width)), max(1, Int(height)))
    }

    static func msPerFrame(elapsed: Double, frames: Int) -> Double {
        elapsed * 1000 / Double(frames)
    }
}
