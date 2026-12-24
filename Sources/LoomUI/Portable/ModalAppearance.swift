import Foundation
import LoomCore
@_exported import enum LoomCore.LoomModalAppear
import LoomGeometry

extension LoomModalAppear {
    var planKind: String {
        switch self {
        case .bottomToCenter: return "bottom"
        case .scaleCenter: return "scale"
        case .scaleFrom: return "rect"
        case .alpha: return "alpha"
        case .none: return "none"
        case .animateBackground: return "background"
        }
    }

    var planSource: Value {
        guard case let .scaleFrom(rect) = self else { return .null }
        return LoomDocumentModal.rectValue(rect)
    }
}

enum ModalTrackValue: Equatable {
    case number(CGFloat)
    case point(CGPoint)
    case rect(CGRect)
}

struct ModalLayerTrack: Equatable {
    let keyPath: String
    let from: ModalTrackValue
    let to: ModalTrackValue
}

struct ModalGrowth {
    static let spring = (mass: CGFloat(5), stiffness: CGFloat(900), damping: CGFloat(88))
    static let start: CGFloat = 0.5
    static let duration = 0.35

    let from: LoomTransform3D
    let to: LoomTransform3D

    init(size: CGSize, scale: CGFloat) {
        let pivot = PixelPivot(size: size, scale: scale)
        from = pivot.scaled(Self.start)
        to = pivot.scaled(1)
    }
}

extension ModalLayerAnimation.Change {
    var track: ModalLayerTrack {
        switch self {
        case let .opacity(from, to): return ModalLayerTrack(keyPath: "opacity", from: .number(from), to: .number(to))
        case let .position(from, to): return ModalLayerTrack(keyPath: "position", from: .point(from), to: .point(to))
        case let .scaleX(from, to): return ModalLayerTrack(keyPath: "transform.scale.x", from: .number(from), to: .number(to))
        case let .scaleY(from, to): return ModalLayerTrack(keyPath: "transform.scale.y", from: .number(from), to: .number(to))
        }
    }
}
