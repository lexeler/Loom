import Foundation
import LoomCore

final class SwappedChildren {
    struct Old {
        let element: Element
        let origin: CGPoint
        let isGone: Bool
    }

    private var link: ElementLink
    private var turn = 0
    private var shown: [(element: Element, origin: CGPoint)] = []
    private(set) var old: [Old] = []
    private(set) var entered: [Element] = []
    private(set) var swap: LoomChildSwap?

    init(_ e: Element) { link = e.link }

    func follow(_ e: Element, turn: Int, at time: Double) {
        guard turn != self.turn || link !== e.link else { return }
        let follows = turn == self.turn + 1 && link === e.link
        self.turn = turn
        if link !== e.link { link = e.link }
        if !follows || swap?.isRunning(at: time) == false { (swap, old, entered) = (nil, [], []) }
        var children: [Element] = []
        Self.gather(e, into: &children)
        if follows {
            let present = Set(children.map(ObjectIdentifier.init)), before = shown.map { Old(element: $0.element, origin: $0.origin, isGone: !present.contains(ObjectIdentifier($0.element))) }
            if before.contains(where: \.isGone) {
                let known = Set(shown.map { ObjectIdentifier($0.element) })
                swap = LoomChildSwap(e.style.contentTransition, animation: e.style.animation, rightToLeft: e.rightToLeft, interruptsFlip: swap?.flips == true, at: time)
                old = swap == nil ? [] : before.filter { Self.isStill($0.element) }
                entered = children.filter { !known.contains(ObjectIdentifier($0)) }
            }
        }
        shown = children.map { ($0, $0.layerFrame.origin) }
    }

    private static func gather(_ e: Element, into children: inout [Element]) {
        for child in e.children where !child.isLazy {
            if child.kind.isTransparent { gather(child, into: &children) } else { children.append(child) }
        }
    }

    private static func isStill(_ e: Element) -> Bool {
        switch e.kind {
        case .media, .scene3D, .particles, .voiceBlob, .textField, .glassWave, .fireTimer: return false
        default: return !e.kind.isFieldInput && e.style.backdrop == .null && e.style.glassGroup < 0 && e.children.allSatisfy(isStill)
        }
    }
}
