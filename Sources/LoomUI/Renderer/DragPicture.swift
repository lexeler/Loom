import Foundation
import LoomCore

extension Screen {
    public func dragPicture() -> (FlightPicture, CGRect)? {
        guard let e = heldElement, let picture = painter.unpressed({ FlightPicture.taken(of: e, in: self, withPadding: false) }) else { return nil }
        return (picture, layer(e).then(placement).bounds(CGRect(origin: .zero, size: e.layerFrame.size)))
    }
}

private extension Painter {
    func unpressed<T>(_ draw: () -> T) -> T {
        let kept = (pressed, fades, presses)
        (pressed, fades, presses) = (nil, PressFades(), PressScales())
        defer { (pressed, fades, presses) = kept }
        return draw()
    }
}
