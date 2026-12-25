import Foundation
import LoomCore
import LoomCoreAnimation

extension ModalMotion {
    func morphFrames(at fractions: [Double], contentSize: CGSize, contentAnchor: CGPoint, hasControl: Bool,
                     controlCornerRadius: CGFloat, cornerRadius: CGFloat, backgroundAlpha: CGFloat?, borderWidth: CGFloat,
                     sampleCoverage: (Double, CGRect) -> CGFloat?) -> [Value] {
        var samples: [Value] = []
        samples.reserveCapacity(fractions.count)
        for fraction in fractions {
            let (rect, sizeFraction) = sample(at: fraction)
            let coverage = sampleCoverage(fraction, rect).map { Value.double($0) } ?? .null
            samples.append(.list([.double(rect.width), .double(rect.height), .double(sizeFraction), coverage]))
        }
        let metrics: Value = .record(["cw": .double(contentSize.width), "ch": .double(contentSize.height),
            "mw": .double(modal.width), "mh": .double(modal.height), "control": .bool(hasControl),
            "start": .double(controlCornerRadius), "end": .double(cornerRadius),
            "transparent": .bool(backgroundAlpha == 0), "border": .double(borderWidth),
            "shadow": .double(NavigationLayout.metrics.dimension("shadow") * (backgroundAlpha ?? 1)),
            "ax": .double(contentAnchor.x), "ay": .double(contentAnchor.y)])
        return NavigationLayout.evaluate("morph", [.list(samples), metrics])["frames"]!.asList!
    }
}
