import LoomCore
import LoomNavigation

struct Pose: Equatable {
    var x = 0.0
    var y = 0.0
    var opacity = 1.0

    mutating func add(_ animation: ModalLayerAnimation, at elapsed: Double) {
        let progress = ModalLayerAnimation.curve(duration: animation.duration, springs: animation.springs).progress(at: elapsed)
        switch animation.change {
        case let .opacity(from, to): opacity *= Double(from).blended(Double(to), progress)
        case let .position(from, to): y += Double(from.y).blended(Double(to.y), progress)
        case .scaleX, .scaleY: break
        }
    }
}
