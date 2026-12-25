import AppKit
import LoomCore

extension LoomView {
    func stretchStrip(_ strip: Element, with event: NSEvent) -> Bool {
        guard strip.style.stripElastic != .none, scrollElasticity != .none, event.hasPreciseScrollingDeltas,
              !event.phase.isEmpty || !event.momentumPhase.isEmpty else { return false }
        if stretchedStrip !== strip { endStripStretch() }
        stretchedStrip = strip
        let x = stripStretch.offset(after: event, from: strip.scrollOffset.x, along: .init(strip), scale: stripScale(strip), at: LoomHostClock.now)
        placeStrip(strip, at: x)
        paceStrip()
        return true
    }

    func releaseStretchedStrip() {
        guard let strip = stretchedStrip, strip.rendered else { return }
        stripStretch.release(from: strip.scrollOffset.x, along: .init(strip), scale: stripScale(strip), at: LoomHostClock.now)
        paceStrip()
    }

    private func stripScale(_ strip: Element) -> CGFloat { max(1, (strip.renderObject as? LoomMotionLayer)?.contentsScale ?? 2) }

    private func paceStrip() {
        if stripStretch.settling == nil {
            stopStripFrames?()
            stopStripFrames = nil
        } else if stopStripFrames == nil {
            stopStripFrames = loomScrollFrames { [weak self] _ in self?.settleStrip() }
        }
    }

    private func settleStrip() {
        guard let strip = stretchedStrip, strip.rendered, let x = stripStretch.settledOffset(at: LoomHostClock.now) else { return endStripStretch() }
        placeStrip(strip, at: x)
        if stripStretch.settling == nil { endStripStretch() }
    }

    private func placeStrip(_ strip: Element, at x: CGFloat) {
        guard x != strip.scrollOffset.x else { return }
        strip.elasticOffsets = true
        strip.scrollOffset.x = x
        applyScroll(strip)
        refreshHover(scrolled: strip)
    }

    func endStripStretch() {
        stopStripFrames?()
        stopStripFrames = nil
        stripStretch.reset()
        stretchedStrip?.elasticOffsets = false
        stretchedStrip = nil
    }
}
