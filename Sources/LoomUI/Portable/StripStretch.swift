import Foundation
import LoomCore

struct LoomStripStretch {
    struct Track: Equatable {
        let furthest: CGFloat
        let width: CGFloat
        let left: Bool
        let right: Bool

        init(furthest: CGFloat, width: CGFloat, left: Bool, right: Bool) {
            (self.furthest, self.width, self.left, self.right) = (furthest, width, left, right)
        }

        init(_ strip: Element) {
            let elastic = strip.style.stripElastic, mirrored = strip.rightToLeft
            self.init(furthest: max(0, strip.contentSize.width - strip.frame.width), width: strip.frame.width,
                      left: mirrored ? elastic.bottom : elastic.top, right: mirrored ? elastic.top : elastic.bottom)
        }

        func stretches(_ x: CGFloat) -> Bool { x < 0 || x > furthest }

        func held(_ x: CGFloat) -> CGFloat {
            min(max(x, left ? -.infinity : 0), right ? .infinity : furthest)
        }

        var geometry: ScrollRubberBandModel.Geometry {
            let far = Double(LoomLayerScrolling.unboundedEdge)
            return .init(minimumOffset: left ? 0 : -far, maximumOffset: Double(furthest) + (right ? 0 : far), clipHeight: Double(width))
        }
    }

    static let steps = 1.0 / 240 ... 1.0 / 30

    private var band: ScrollRubberBandModel?
    private var time: Double?
    private(set) var settling: LoomGlidePlan?

    mutating func reset() { self = LoomStripStretch() }

    mutating func offset(after event: LoomInputEvent, from x: CGFloat, along track: Track, scale: CGFloat, at now: Double) -> CGFloat {
        let phase = event.eventPhase, dx = event.scrollingDeltaX
        let elapsed = min(max(event.timestamp - (time ?? event.timestamp), Self.steps.lowerBound), Self.steps.upperBound)
        time = event.timestamp
        if phase.contains(.began) || phase.contains(.mayBegin) { (settling, band) = (nil, nil) }
        guard settling == nil else { return x }
        guard !phase.isEmpty else {
            let next = x - dx
            guard dx != 0, track.stretches(next), track.held(next) == next else { return track.held(next) }
            settle(from: x, velocity: -dx / elapsed, along: track, scale: scale, at: now)
            return x
        }
        var moved = x
        if dx != 0 {
            var model = band ?? ScrollRubberBandModel(geometry: track.geometry, scrollPosition: Double(x), pointsPerPixel: Double(1 / max(1, scale)))
            model.geometry = track.geometry
            if abs(model.scrollPosition - Double(x)) > 1e-6 { model.setScrollPosition(Double(x)) }
            model.addDelta(Double(dx), velocity: 0)
            moved = track.held(CGFloat(model.scrollPosition))
            band = model
        }
        if phase.contains(.ended) || phase.contains(.cancelled) { release(from: moved, along: track, scale: scale, at: now) }
        return moved
    }

    mutating func release(from x: CGFloat, along track: Track, scale: CGFloat, at now: Double) {
        band = nil
        if settling == nil, track.stretches(x) { settle(from: x, velocity: 0, along: track, scale: scale, at: now) }
    }

    private mutating func settle(from x: CGFloat, velocity: CGFloat, along track: Track, scale: CGFloat, at now: Double) {
        settling = LoomGlidePlan(at: now, from: x, velocity: velocity, maxY: track.furthest, clipHeight: track.width, bounceTop: track.left, bounceBottom: track.right, scale: scale)
    }

    mutating func settledOffset(at now: Double) -> CGFloat? {
        guard let plan = settling else { return nil }
        if now >= plan.finish { settling = nil }
        return plan.offset(at: now)
    }
}
