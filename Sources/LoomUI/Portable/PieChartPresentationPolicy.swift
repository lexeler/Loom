import Foundation
import LoomCore

struct PieChartParticleKeyframes {
    let initial: (position: CGPoint, alpha: Float, scale: CGFloat)
    private(set) var positions: [CGPoint] = []
    private(set) var positionTimes: [Double] = []
    private(set) var alphas: [Float] = []
    private(set) var scales: [CGFloat] = []
    private(set) var discreteTimes: [Double] = []
    let duration: Double

    init?(_ track: PieChartParticles.Track) {
        guard let first = track.cycle.first else { return nil }
        initial = (track.point(first.start), first.alpha, first.scale)
        duration = track.total
        _ = track.frames { life, start, end, from, to in
            positions += [start, end]
            positionTimes += [from, to]
            alphas.append(life.alpha)
            scales.append(life.scale)
            discreteTimes.append(from)
        }
        discreteTimes.append(1)
    }
}
