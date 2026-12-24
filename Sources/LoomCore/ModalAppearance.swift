import Foundation

public enum LoomModalAppear: Equatable {
    case bottomToCenter
    case scaleCenter
    case scaleFrom(CGRect)
    case alpha
    case none
    case animateBackground
}

public struct ModalLayerAnimation: Equatable {
    public enum Change: Equatable {
        case opacity(from: CGFloat, to: CGFloat)
        case position(from: CGPoint, to: CGPoint)
        case scaleX(from: CGFloat, to: CGFloat)
        case scaleY(from: CGFloat, to: CGFloat)
    }

    public let change: Change
    public let duration: Double
    public let springs: Bool

    public static func fade(from: CGFloat, to: CGFloat, duration: Double, springs: Bool = false) -> ModalLayerAnimation {
        ModalLayerAnimation(change: .opacity(from: from, to: to), duration: duration, springs: springs)
    }

    public static func spring(_ change: Change, duration: Double) -> ModalLayerAnimation {
        ModalLayerAnimation(change: change, duration: duration, springs: true)
    }

    public static func curve(duration: Double, springs: Bool) -> LoomCurve {
        LoomCurve(kind: springs ? .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5) : .timing("easeOut"), duration: duration, delay: 0)
    }
}

public struct ModalEntrance: Equatable {
    public static let backdrop = ModalLayerAnimation.fade(from: 0, to: 1, duration: 0.15)
    public static let contentBelow = ModalLayerAnimation.fade(from: 0.1, to: 1, duration: 0.4, springs: true)

    public let container: [ModalLayerAnimation]
    public let effect: ModalLayerAnimation?
    public let grows: Bool

    public init(_ appear: LoomModalAppear, to frame: CGRect, fullScreen: Bool) {
        let fade = ModalLayerAnimation.fade(from: 0.1, to: 1, duration: 0.25, springs: true)
        switch appear {
        case .alpha, .animateBackground:
            container = []
        case .bottomToCenter where !fullScreen:
            let lifted = CGPoint(x: frame.origin.x, y: frame.origin.y + 100)
            container = [fade, .spring(.position(from: lifted, to: frame.origin), duration: 0.2)]
        case let .scaleFrom(rect) where !fullScreen:
            let scale = ModalExit.scale(of: rect, in: frame)
            container = [
                .fade(from: 0.1, to: 1, duration: 0.15, springs: true),
                .spring(.position(from: rect.origin, to: frame.origin), duration: 0.3),
                .spring(.scaleX(from: scale.x, to: 1), duration: 0.3),
                .spring(.scaleY(from: scale.y, to: 1), duration: 0.3)
            ]
        case .bottomToCenter, .scaleCenter, .scaleFrom, .none:
            container = [fade]
        }
        effect = appear == .animateBackground ? .fade(from: 0, to: 1, duration: 0.2) : nil
        grows = appear == .scaleCenter && !fullScreen
    }
}

public enum ModalExit {
    public static let fade = ModalLayerAnimation.fade(from: 1, to: 0, duration: 0.25)

    public static func flight(from frame: CGRect, to target: CGRect) -> [ModalLayerAnimation] {
        let scale = scale(of: target, in: frame)
        return [
            .spring(.position(from: frame.origin, to: target.origin), duration: 0.25),
            .spring(.scaleX(from: 1, to: scale.x), duration: 0.25),
            .spring(.scaleY(from: 1, to: scale.y), duration: 0.25)
        ]
    }

    public static func scale(of rect: CGRect, in frame: CGRect) -> CGPoint {
        CGPoint(x: rect.width / max(1, frame.width), y: rect.height / max(1, frame.height))
    }
}

public struct ModalDimHandover {
    public let times: [Double]
    public let alphas: [CGFloat]

    public init(of own: CGFloat, against other: CGFloat, showing: Bool, steps: Int = 10) {
        let progress = (0 ... steps).map { CGFloat($0) / CGFloat(steps) }
        times = progress.map { Double($0) }
        alphas = progress.map { value in
            let otherOpacity = showing ? 1 - value : value
            return Self.alpha(of: own, under: 1 - other * otherOpacity)
        }
    }

    public static func alpha(of own: CGFloat, under light: CGFloat) -> CGFloat { max(0, 1 - (1 - own) / light) }
}
