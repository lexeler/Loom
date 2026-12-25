#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation
import LoomUI

protocol PlacedPane: LoomHostView {
    func place(_ frame: CGRect, clip: CGRect, in window: UInt32)
    func unplace()
    func takeFocus(step: Int32)
}

struct PaneText {
    let caret: CGRect
    let fontSize: Double
    let ink: Ink
    let paper: Ink
    let isSecret: Bool
    let composed: String
}

enum PaneEdit: Equatable {
    case insert(String)
    case paste(String)
    case compose(String)
}

protocol PaintedPane: PlacedPane, LoomFocusObserver {
    var picture: UInt32? { get }
    var cursor: UInt32 { get }
    var text: PaneText? { get }
    func edit(_ change: PaneEdit)
    func mouse(_ kind: UInt32, at point: CGPoint, button: UInt32, clicks: UInt32, modifiers: UInt32)
    func scroll(at point: CGPoint, dx: Double, dy: Double, modifiers: UInt32)
}
#endif
