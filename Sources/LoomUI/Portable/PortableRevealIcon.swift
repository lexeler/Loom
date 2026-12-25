#if LOOM_PORTABLE
import Foundation
import LoomCore

public struct LoomRevealIcon {
    public let layer: SimpleLayer
    public let size: CGSize
    public let verticalOffset: CGFloat
    public let setPlaying: (Bool) -> Void

    public init(layer: SimpleLayer, size: CGSize, verticalOffset: CGFloat, setPlaying: @escaping (Bool) -> Void) {
        (self.layer, self.size, self.verticalOffset, self.setPlaying) = (layer, size, verticalOffset, setPlaying)
    }
}

public typealias LoomRevealIconFactory = (_ action: String, _ color: LoomColor, _ maxSide: CGFloat, _ displayScale: CGFloat) -> LoomRevealIcon?
#endif
