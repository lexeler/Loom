import Foundation
import LoomGeometry

enum PieChartSectionPlan {
    static let fontCacheLimit = 64
    static let labelCacheLimit = 256

    static func replicatorAngle(instances: Int) -> CGFloat {
        guard instances > 0 else { return 0 }
        return 2 * .pi / CGFloat(instances)
    }

    static func particleScale(_ imageScale: CGFloat) -> CGFloat {
        max(1, imageScale)
    }

    static func particleSize(pixelWidth: Int, pixelHeight: Int, imageScale: CGFloat) -> CGSize {
        let factor = particleScale(imageScale)
        return CGSize(width: CGFloat(pixelWidth) / factor, height: CGFloat(pixelHeight) / factor)
    }
}
