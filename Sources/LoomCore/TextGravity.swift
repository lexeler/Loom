import Foundation

public enum LoomTextGravity: UInt8 {
    case center, left, right

    @inlinable
    public init(_ align: Align, text: CGFloat, in width: CGFloat, inset: Insets) {
        guard align == .start || align == .end else {
            self = .center
            return
        }
        let side = align == .start ? inset.leading : inset.trailing
        guard width >= ceil(side + text + LoomTextOutset.standard.width) + 1, width - inset.horizontal >= text - 0.5 else {
            self = .center
            return
        }
        self = align == .start ? .left : .right
    }

    public func origin(of view: CGSize, in shown: CGSize) -> CGPoint {
        let x = shown.width - view.width, y = (shown.height - view.height) / 2
        switch self {
        case .center: return CGPoint(x: x / 2, y: y)
        case .left: return CGPoint(x: 0, y: y)
        case .right: return CGPoint(x: x, y: y)
        }
    }
}
