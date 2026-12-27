import Foundation
import LoomCore
import CLoomBridge

extension LoomRevealGeometry {
    func shows(rowY: CGFloat, rowHeight: CGFloat, offset: CGFloat) -> Bool {
        if loomRustControls { return loom_reveal_shows(rowY, rowHeight, offset, insetTop, insetBottom, viewport) }
        let roundedBottom = (rowY + offset - insetTop).rounded() + rowHeight + insetTop - offset
        return rowY >= 0 && rowY + rowHeight <= viewport && (insetBottom == 0 || roundedBottom <= viewport - insetBottom)
    }
}
