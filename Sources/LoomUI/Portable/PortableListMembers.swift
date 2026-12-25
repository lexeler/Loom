#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public extension LoomView {
    var lazyViewportPadding: CGFloat {
        get { hostRules.rowPadding }
        set { hostRules.rowPadding = newValue.isFinite ? min(max(0, newValue), 0.25) : 0.25 }
    }

    var lazyKeep: CGFloat {
        get { hostRules.rowKeep ?? 4 }
        set { hostRules.rowKeep = newValue }
    }

    var rigidListRows: Bool {
        get { hostRules.rigidRows }
        set { hostRules.rigidRows = newValue }
    }

    var suppressesRowMotion: Bool {
        get { hostRules.suppressesRowMotion }
        set { hostRules.suppressesRowMotion = newValue }
    }

    var fadesOffscreenListMoves: Bool {
        get { hostRules.fadesOffscreenMoves }
        set { hostRules.fadesOffscreenMoves = newValue }
    }

    var listMoveBackdrop: String? {
        get { hostRules.moveBackdrop }
        set { hostRules.moveBackdrop = newValue }
    }

    var fractionalLayerFrameIDs: Set<String> {
        get { hostRules.fractionalFrameIDs }
        set {
            guard hostRules.fractionalFrameIDs != newValue else { return }
            hostRules.fractionalFrameIDs = newValue
            LoomHostMotion.requestFrame(in: window)
        }
    }
}
#endif
