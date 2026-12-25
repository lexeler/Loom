#if LOOM_PORTABLE
import Foundation
import LoomCore

public final class LoomVideoLayer: SimpleLayer {
    public var onTransformChange: (() -> Void)?
    public var preventsCapture: Bool { get { isHeldFromCapture } set { isHeldFromCapture = newValue } }

    public var quarterTurns: Int {
        let turns = Int((atan2(affineTransform.b, affineTransform.a) / (.pi / 2)).rounded())
        return (turns % 4 + 4) % 4
    }

    override var placedTransform: LoomTransform { .identity }

    public override func setAffineTransform(_ transform: LoomTransform) {
        guard transform != affineTransform else { return }
        super.setAffineTransform(transform)
        onTransformChange?()
    }
}

public enum LoomEffects {
    public static func videoLayer() -> LoomVideoLayer { LoomVideoLayer() }
}
#endif
