import Foundation
import LoomCore

extension LoomView {
    @discardableResult
    func openMenu(_ e: Element, event: LoomPlatformEvent, local: CGPoint? = nil) -> Bool {
        guard let action = e.style.onMenu, !(runtime.hasBusy && e.isInBusySubtree) else { return false }
        menuEvent = event; defer { menuEvent = nil }
        let point = convert(event.locationInWindow, from: nil)
        runtime.perform(action: action, on: e, arguments: e.style.menuPoint ? local.map { [.double($0.x), .double($0.y), .double(point.x), .double(point.y), .int(-1)] } ?? menuPointArguments(e, at: point) : [])
        return true
    }

    func takesSecondaryPress(_ event: LoomPlatformEvent) -> Bool {
        releasePointerLock(); let point = convert(event.locationInWindow, from: nil)
        return onHostSecondaryPointer?(event, point) == true || openContextMenu(event, at: point)
    }
}
