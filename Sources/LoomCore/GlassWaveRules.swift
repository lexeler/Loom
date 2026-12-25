import Foundation
import LoomGeometry

public extension LoomGlassWaveSpec {
    func color(at index: Int) -> Value {
        index < colors.count ? colors[index] : colors.first ?? .null
    }
}

public enum LoomGlassWaveRuntimePlan {
    public static let sourceName = "loom.glassWave.displacement"
    public static let colorDuration = 0.3
    public static let barAlphas: [Double] = [0.35, 0.55, 1]
    public static let discAlphas: [Double] = [0.15, 0.3, 1]

    public static func step(_ seconds: Double) -> Double {
        seconds > 0 ? min(0.05, seconds) : 1 / 60
    }

    public static func colorProgress(elapsed: Double) -> Double {
        min(1, max(0, elapsed / colorDuration))
    }

    public static func shouldFadePalette(hadPalette: Bool, visible: Bool, reducesMotion: @autoclosure () -> Bool, hasDriver: Bool, hadShown: Bool) -> Bool {
        hadPalette && visible && !reducesMotion() && hasDriver && hadShown
    }

    public static func shouldAnimateWave(isFlat: Bool, reducesMotion: @autoclosure () -> Bool, discSettled: Bool?, specAnimated: Bool, appActive: @autoclosure () -> Bool) -> Bool {
        guard !isFlat, !reducesMotion() else { return false }
        return discSettled.map { !$0 } ?? (specAnimated && appActive())
    }
}

public struct LoomGlassWaveShapes {
    public private(set) var model: LoomGlassWaveModel?
    public private(set) var disc: LoomGlassDiscModel?
    private var heard: Double?

    public init() {}

    public mutating func configure(_ next: LoomGlassWaveSpec, after previous: LoomGlassWaveSpec) -> Bool {
        let restarts = model == nil || next.seed != previous.seed || next.crests != previous.crests
        if restarts {
            model = LoomGlassWaveModel(crests: next.crests, seed: next.seed)
            heard = nil
        }
        if next.disc == nil {
            disc = nil
        } else if disc == nil || restarts {
            disc = LoomGlassDiscModel(seed: next.seed)
        }
        disc?.setActive(next.animated)
        return restarts
    }

    public mutating func hears(_ level: Double) -> Bool {
        guard level != heard else { return false }
        heard = level
        return true
    }

    public mutating func setLevel(_ level: Double, of spec: LoomGlassWaveSpec) {
        let share = CGFloat(level) / spec.maxLevel
        model?.setLevel(share)
        disc?.setLevel(share)
    }

    public mutating func advance(by seconds: Double) {
        if disc != nil { disc?.advance(by: CGFloat(seconds)) } else { model?.advance(by: CGFloat(seconds)) }
    }

    public func parameters(width: CGFloat, spec: LoomGlassWaveSpec) -> [Float]? {
        if let disc, let side = spec.disc { return disc.parameters(disc: side, flat: spec.flat) }
        return model?.parameters(width: width, spec: spec)
    }
}
