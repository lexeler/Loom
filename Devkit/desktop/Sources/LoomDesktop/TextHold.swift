import Foundation
import LoomCore

extension Typesetter.Placed {
    func held(in shown: CGSize) -> CGPoint {
        guard let view else { return .zero }
        let inset = Insets(top: 0, leading: origin.x, bottom: 0, trailing: view.width - origin.x - CGFloat(width))
        return LoomTextGravity(align, text: block.size.width, in: view.width, inset: inset).origin(of: view, in: shown)
    }
}

extension HostedText.Placed {
    func held(in shown: CGSize) -> CGPoint { LoomTextGravity.center.origin(of: view, in: shown) }
}
