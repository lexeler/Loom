import Foundation
import LoomCore

struct CounterGlyphLayout: Equatable {
    static let pad: CGFloat = 4

    let phase: CGFloat
    let size: CGSize
    let anchor: CGPoint
    var inset: Insets { Insets(top: Self.pad, leading: Self.pad + phase, bottom: Self.pad, trailing: Self.pad + 1 - phase) }

    init(text: CGSize, offset: CGFloat, advance: CGFloat, mid: CGFloat, scale: CGFloat) {
        let pad = Self.pad, scale = max(1, scale)
        phase = offset - floor(offset * scale) / scale
        size = CGSize(width: text.width + pad * 2 + 1, height: text.height + pad * 2)
        anchor = CGPoint(x: (pad + phase + advance / 2) / size.width, y: (pad + mid) / size.height)
    }

    static func origin(of size: CGSize, in content: CGRect, align: Align) -> CGPoint {
        let dx: CGFloat
        switch align {
        case .center: dx = ((content.width - size.width) / 2).rounded()
        case .end: dx = content.width - size.width
        default: dx = 0
        }
        return CGPoint(x: content.minX + max(0, dx), y: content.minY + max(0, ((content.height - size.height) / 2).rounded()))
    }
}
