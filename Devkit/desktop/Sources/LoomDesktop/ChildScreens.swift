import Foundation
import LoomCore

final class ChildScreens {
    private struct Written {
        weak var element: Element?
        weak var screen: Screen?
        let stamp: UInt32
        let state: Value
    }

    private var written: [ObjectIdentifier: Written] = [:]

    static func takesOffer(_ e: Element, _ offered: CGSize) -> Bool {
        let s = e.style
        if offered.height.isFinite, s.maxHeight == .infinity || (s.grow > 0 && e.layoutParentKind == .vstack) { return true }
        return offered.width.isFinite && s.maxWidth == .infinity && (s.aspect ?? 0) > 0
    }

    func write(_ e: Element, to screen: Screen) {
        let id = ObjectIdentifier(e)
        let known = written[id].flatMap { $0.element === e && $0.screen === screen ? $0 : nil }
        guard known?.stamp != e.styleStamp else { return }
        if known == nil { written = written.filter { $0.value.element != nil } }
        let state = e.style.embedState
        written[id] = Written(element: e, screen: screen, stamp: e.styleStamp, state: state)
        LoomChildDocumentPolicy.writeChanges(from: known?.state ?? .null, to: state) { screen.runtime.set($0, $1) }
    }
}

extension Screen {
    func beginAhead(of window: Screen, at time: Double) {
        guard !isDrawn(with: window), beganNumber != window.frameNumber else { return }
        beganNumber = window.frameNumber
        stepSlides(at: time)
        _ = startSlides(at: time)
        if !slides.isEmpty { painter.asksFrame(1.0 / 60) }
        painter.beginAhead(in: shownSize, at: time)
    }
}
