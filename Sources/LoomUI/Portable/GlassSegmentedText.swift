import Foundation
import LoomCore

enum LoomGlassSegmentedText {
    static let font = LoomFont.systemFont(ofSize: CGFloat(MetalGlassSegmentedLayout.fontSize))

    static func advance(_ s: String) -> Double {
        Double(LoomCoreTextBackend.line(s, font: font).metrics.width)
    }

    static func layout(_ labels: [String], size: MetalGlassSegmentSize) -> MetalGlassSegmentedLayout {
        MetalGlassSegmentedLayout(labels: labels, advances: labels.map(advance), size: size)
    }
}
