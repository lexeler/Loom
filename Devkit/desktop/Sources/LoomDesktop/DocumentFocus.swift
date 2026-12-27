#if LOOM_PORTABLE
import LoomCore
import LoomUI

extension OpenedDocument {
    func holdFocus() {
        if let focus = (screens + [keyView.screen].compactMap({ $0 })).lazy.compactMap({ $0.heldFocus() }).first { held = focus }
    }
}

extension Documents {
    func returnFocus() {
        guard let layer = reader, let focus = layer.held else { return }
        layer.held = nil
        if layer.screen.giveBack(focus) { returned = focus.element }
    }

    func ignores(repeat isRepeat: Bool) -> Bool {
        if !isRepeat { returned = nil }
        return returned != nil && returned === reader?.screen.heldFocus()?.element
    }
}
#endif
