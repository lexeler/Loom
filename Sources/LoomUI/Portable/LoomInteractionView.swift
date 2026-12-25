#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public final class LoomInteractionView: LoomHostView {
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
}
#endif
