import CLoomBridge
import LoomCore
import Foundation
import LoomNavigation

protocol NavigationSwipeStage {
    var pageIsMoving: Bool { get }
    var isCovered: Bool { get }
    var pointerIsClaimed: Bool { get }
    var canGoBack: Bool { get }
    var hasOpenSwipe: Bool { get }
    func announce(_ swipe: LoomSwipeTracker)
    func begin()
    func track(_ distance: CGFloat) -> CGFloat
    func unlock()
    func goBack()
    func abort()
    func settle(animated: Bool)
}

extension LoomSwipeTracker {
    mutating func navigate(_ stage: NavigationSwipeStage, animated: Bool) -> Bool {
        if loomRustControls {
            var command: UInt8 = 0, answer = false
            while true {
                command = loom_nav_swipe(direction == .back, phase.rawValue, command, answer)
                switch command {
                case 1: answer = stage.pageIsMoving
                case 2: answer = stage.isCovered
                case 3: answer = stage.pointerIsClaimed
                case 4: stage.announce(self)
                case 5: answer = stage.canGoBack
                case 6: stage.begin(); return true
                case 7: settle(at: stage.track(distance))
                case 8: stage.unlock()
                case 9: stage.goBack()
                case 10: answer = stage.hasOpenSwipe
                case 11: stage.abort()
                case 12: stage.settle(animated: animated)
                default: return false
                }
            }
        }
        guard direction == .back else { return false }
        if phase == .began, stage.pageIsMoving || stage.isCovered || stage.pointerIsClaimed { return false }
        stage.announce(self)
        switch phase {
        case .began: guard stage.canGoBack else { return false }; stage.begin(); return true
        case .changed: settle(at: stage.track(distance))
        case .committed:
            stage.unlock()
            if !stage.isCovered { stage.goBack() }
            if stage.hasOpenSwipe { stage.abort() }
        case .cancelled: stage.settle(animated: animated)
        }
        return false
    }
}
