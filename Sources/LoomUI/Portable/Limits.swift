import Foundation
import LoomCore

struct LoomLimits: Equatable {
    let particles: Float
    let replicas: Int
    let blur: CGFloat
    let duration: Double
    let repeats: Float

    static func of(_ trust: LoomTrust) -> LoomLimits {
        let motion = LoomMotionLimits.of(trust)
        return trust == .untrusted
            ? LoomLimits(particles: 300, replicas: LoomReplicas.limit(trust), blur: trust.blurLimit, duration: motion.duration, repeats: motion.repeats)
            : LoomLimits(particles: 5000, replicas: LoomReplicas.limit(trust), blur: trust.blurLimit, duration: motion.duration, repeats: motion.repeats)
    }
}
