#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomInteractionView: LoomHostView, LoomInteractionProxy {
    weak var host: LoomView?
    let elementId: String
    var capturesSnapshot = true

    init(host: LoomView, elementId: String) {
        self.host = host
        self.elementId = elementId
        super.init(frame: .zero)
        isEventLess = true
    }

    required public init(frame: CGRect) {
        elementId = ""
        super.init(frame: frame)
    }

    public var elementSnapshot: LoomPixelImage? {
        capturesSnapshot ? host?.snapshot(id: elementId) : nil
    }

    var isHeld: Bool { LoomInteractionRules.isHeld(isHidden: isHidden, opacity: Float(alphaValue)) }

    func place(_ frame: CGRect, cornerRadius: CGFloat) {
        if self.frame != frame { self.frame = frame }
        if self.cornerRadius != cornerRadius { self.cornerRadius = cornerRadius }
    }

    func detach() {
        if superview === host { removeFromSuperview() }
        host = nil
    }
}
#endif
