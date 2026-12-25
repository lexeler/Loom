import Foundation
import LoomCore

struct LoomLimits: Equatable {
    let particles: Float
    let replicas: Int
    let blur: CGFloat
    let duration: Double
    let repeats: Float

    static func of(_ trust: LoomTrust) -> LoomLimits {
        trust == .untrusted
            ? LoomLimits(particles: 300, replicas: LoomReplicas.limit(trust), blur: trust.blurLimit, duration: 10, repeats: 100)
            : LoomLimits(particles: 5000, replicas: LoomReplicas.limit(trust), blur: trust.blurLimit, duration: 600, repeats: .infinity)
    }
}
