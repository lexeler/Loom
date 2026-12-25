import Foundation
import LoomCore

protocol ModalHeldSource: AnyObject {
    var isHidden: Bool { get set }
    var heldOpacity: Float? { get set }
    var hostsVisualEffect: Bool { get }
    func holdDidChange(_ isHeld: Bool)
}

private enum ModalRestoration {
    case hidden(Bool)
    case opacity(Float?)
}

private var heldSources = LoomWeakMap<AnyObject, (holds: Int, restoration: ModalRestoration)>()

final class ModalSourceHold<Source: ModalHeldSource> {
    private(set) weak var source: Source?

    func hold(_ view: Source) {
        release()
        source = view
        if let held = heldSources[view] {
            heldSources[view] = (held.holds + 1, held.restoration)
            return
        }
        if view.hostsVisualEffect {
            heldSources[view] = (1, .hidden(view.isHidden))
            view.isHidden = true
        } else {
            heldSources[view] = (1, .opacity(view.heldOpacity))
            view.heldOpacity = 0
        }
        view.holdDidChange(true)
    }

    func release() {
        guard let view = source, let held = heldSources[view] else { return }
        source = nil
        guard held.holds == 1 else {
            heldSources[view] = (held.holds - 1, held.restoration)
            return
        }
        heldSources[view] = nil
        switch held.restoration {
        case let .hidden(hidden): view.isHidden = hidden
        case let .opacity(opacity): if let opacity { view.heldOpacity = opacity }
        }
        view.holdDidChange(false)
    }
}
