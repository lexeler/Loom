#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

enum LoomSlotSurface {
    static let maskName = "loom.slotFade"

    static func apply(_ element: Element, to host: LoomHost) {
        guard let view = host.childHosts.first?.hostView else { return }
        guard let fade = LoomSlotSurfacePlan(element.style).fade else {
            if let content = view.madeLayer, content.slotFade != nil { content.mask = nil }
            return
        }
        guard let content = view.layer else { return }
        let mask = content.slotFade ?? LoomGradientLayer()
        if content.mask !== mask {
            mask.name = maskName
            mask.colors = LoomSlotFade.strengths.map { LoomColor.loomSRGB(red: 0, green: 0, blue: 0, alpha: CGFloat($0)) }
            content.mask = mask
        }
        mask.frame = CGRect(origin: .zero, size: content.bounds.size)
        let step = fade.step(from: mask.locations?.map(\.doubleValue), shown: mask.shownLocations)
        guard step != .stay else { return }
        mask.locations = fade.locations.map { NSNumber(value: $0) }
        if case let .move(from, curve) = step { mask.apply(curve, keyPath: "locations", from: from, to: fade.locations) }
    }
}

extension LoomGradientLayer {
    var shownFade: [Double]? { shownLocations.flatMap { LoomSlotFade.hides($0) ? $0 : nil } }
}

extension SimpleLayer {
    var slotFade: LoomGradientLayer? { (mask as? LoomGradientLayer).flatMap { $0.name == LoomSlotSurface.maskName ? $0 : nil } }
}
#endif
